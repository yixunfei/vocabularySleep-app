import 'dart:ui' show FramePhase;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/word_row.dart';
import 'learning_page_profile_support.dart';

Future<Map<String, Object?>> sampleSearchMode(
  WidgetTester tester,
  AppState state,
  Finder library,
  Finder input,
  Finder rows,
  String hitQuery,
  int expectedId,
  Set<int> expectedIds,
) async {
  await profileUntil(tester, () => !state.wordbookSearchInProgress);
  await tester.pumpAndSettle();
  final hits = <int>[], misses = <int>[];
  for (var round = 0; round < 30; round++) {
    // Start with a miss so the first hit cannot reuse the previous mode query.
    for (final hit in [false, true]) {
      final query = hit ? hitQuery : '龘龘龘龘龘龘';
      await scrollSearchToTop(tester, library);
      final watch = Stopwatch()..start();
      await tester.enterText(input, query);
      await profileUntil(tester, () {
        if (state.searchQuery != query || state.wordbookSearchInProgress) {
          return false;
        }
        final shown = tester.widgetList<WordRow>(rows).map((w) => w.word.id);
        // A complete scope can auto-follow the current word far from its first
        // match. Verify visible membership here and first-row order after top.
        return hit
            ? shown.isNotEmpty && shown.every(expectedIds.contains)
            : shown.isEmpty;
      });
      await tester.pump(const Duration(milliseconds: 16));
      watch.stop();
      if (round >= 5) (hit ? hits : misses).add(watch.elapsedMicroseconds);
      if (hit) {
        await scrollSearchToTop(tester, library);
        expect(tester.widgetList<WordRow>(rows).first.word.id, expectedId);
      }
    }
  }
  await scrollSearchToTop(tester, library);
  return {
    'hitQuery': hitQuery,
    'expectedFirstId': expectedId,
    'hitMicros': hits,
    'missMicros': misses,
    'hit': profileStats(hits),
    'miss': profileStats(misses),
  };
}

Future<Map<String, Object?>> verifySearchPagination(
  WidgetTester tester,
  Finder library,
  Finder rows,
  List<int> expectedIds, {
  int prefixLength = 65,
  bool sampleFrames = false,
}) async {
  final scroll = find.descendant(
    of: library,
    matching: find.byType(CustomScrollView),
  );
  final controller = tester.widget<CustomScrollView>(scroll).controller!;
  final prefix = expectedIds.take(prefixLength).toList();
  final counts = <String, int>{};
  final frameReports = <String, Object?>{};
  await scrollSearchToTop(tester, library);
  for (final reverse in [false, true]) {
    final frames = <FrameTiming>[];
    void collect(List<FrameTiming> batch) => frames.addAll(batch);
    if (sampleFrames) {
      await tester.pumpAndSettle();
      await Future<void>.delayed(const Duration(seconds: 1));
      SchedulerBinding.instance.addTimingsCallback(collect);
    }
    try {
      final observed = <int>{};
      var stationary = 0;
      var drags = 0;
      for (; drags < 600; drags++) {
        final window = tester
            .widgetList<WordRow>(rows)
            .map((r) => r.word.id!)
            .toList();
        expect(
          window.toSet().length,
          window.length,
          reason: 'Duplicate built rows',
        );
        final indexes = window.map(expectedIds.indexOf).toList();
        expect(
          indexes.every((i) => i >= 0),
          isTrue,
          reason: 'Unexpected result',
        );
        for (var i = 1; i < indexes.length; i++) {
          expect(
            indexes[i],
            indexes[i - 1] + 1,
            reason: 'Missing/reordered row',
          );
        }
        observed.addAll(window);
        if (observed.contains(reverse ? prefix.first : prefix.last)) break;
        final before = controller.offset;
        final rect = tester.getRect(scroll);
        final start = Offset(
          rect.center.dx,
          reverse ? rect.top + 120 : rect.bottom - 120,
        );
        final delta = Offset(0, reverse ? 200 : -200);
        if (sampleFrames) {
          await tester.timedDragFrom(
            start,
            delta,
            const Duration(milliseconds: 250),
            frequency: 60,
          );
        } else {
          await tester.dragFrom(start, delta);
        }
        for (var frame = 0; frame < 4; frame++) {
          await tester
              .pump(const Duration(milliseconds: 50))
              .timeout(const Duration(seconds: 5));
        }
        stationary = (controller.offset - before).abs() < 1
            ? stationary + 1
            : 0;
        expect(
          stationary,
          lessThan(10),
          reason: 'Scroll gesture made no progress',
        );
        if (drags % 50 == 0) {
          debugPrint(
            'SEARCH_SCROLL reverse=$reverse drag=$drags offset=${controller.offset} observed=${observed.length}',
          );
        }
      }
      expect(drags, lessThan(600), reason: 'Pagination stopped advancing');
      expect(
        observed.containsAll(prefix),
        isTrue,
        reason: 'Skipped prefix rows',
      );
      counts[reverse ? 'reverseDragCount' : 'dragCount'] = drags;
      counts[reverse ? 'reverseObservedCount' : 'observedCount'] =
          observed.length;
      if (sampleFrames) {
        await tester.pumpAndSettle();
        await Future<void>.delayed(const Duration(seconds: 1));
        expect(
          frames.length,
          greaterThan(100),
          reason: 'No usable native frame sample',
        );
        final build = frames
            .map((f) => f.buildDuration.inMicroseconds)
            .toList();
        final raster = frames
            .map((f) => f.rasterDuration.inMicroseconds)
            .toList();
        final total = frames.map((f) => f.totalSpan.inMicroseconds).toList();
        frameReports[reverse ? 'reverse' : 'forward'] = {
          'build': profileStats(build),
          'raster': profileStats(raster),
          'totalSpan': profileStats(total),
          'over16667Micros': frames
              .where(
                (f) =>
                    f.buildDuration.inMicroseconds > 16667 ||
                    f.rasterDuration.inMicroseconds > 16667,
              )
              .length,
          'rawFrames': [
            for (final f in frames)
              {
                'vsyncStartMicros': f.timestampInMicroseconds(
                  FramePhase.vsyncStart,
                ),
                'buildMicros': f.buildDuration.inMicroseconds,
                'rasterMicros': f.rasterDuration.inMicroseconds,
                'totalSpanMicros': f.totalSpan.inMicroseconds,
              },
          ],
        };
      }
    } finally {
      if (sampleFrames) {
        SchedulerBinding.instance.removeTimingsCallback(collect);
      }
    }
  }
  return {
    if (sampleFrames) 'frames': frameReports,
    'query': 'tion',
    'verifiedPrefixIds': prefix,
    ...counts,
    'pageBoundaries': [
      for (var edge = 20; edge < prefixLength; edge += 20) edge,
    ],
    'windowOrderAndUniquenessVerified': true,
    'reversePrefixVerified': true,
  };
}

Future<void> scrollSearchToTop(WidgetTester tester, Finder library) async {
  final scroll = tester.widget<CustomScrollView>(
    find.descendant(of: library, matching: find.byType(CustomScrollView)),
  );
  // Search completion can schedule a current-word scroll in a later frame.
  // Let it finish, then verify top position rather than assuming one jump won.
  for (var attempt = 0; attempt < 10; attempt++) {
    final top = find.descendant(
      of: library,
      matching: find.byIcon(Icons.vertical_align_top_rounded),
    );
    if (top.evaluate().isNotEmpty) {
      await tester.tap(top);
    } else {
      scroll.controller!.jumpTo(0);
    }
    for (var frame = 0; frame < 4; frame++) {
      await tester
          .pump(const Duration(milliseconds: 50))
          .timeout(const Duration(seconds: 5));
    }
    if (scroll.controller!.offset.abs() < .5 &&
        find
            .descendant(of: library, matching: find.byType(TextField))
            .evaluate()
            .isNotEmpty) {
      return;
    }
  }
  throw StateError('Search header did not remain at the top');
}

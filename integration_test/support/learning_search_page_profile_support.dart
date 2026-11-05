import 'package:flutter/material.dart';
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
        return hit ? shown.contains(expectedId) : shown.isEmpty;
      });
      await tester.pump(const Duration(milliseconds: 16));
      watch.stop();
      if (round >= 5) (hit ? hits : misses).add(watch.elapsedMicroseconds);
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
  List<int> expectedIds,
) async {
  const prefixLength = 65;
  final observed = <int>{};
  final scroll = find.descendant(
    of: library,
    matching: find.byType(CustomScrollView),
  );
  var drags = 0;
  var stationary = 0;
  final controller = tester.widget<CustomScrollView>(scroll).controller!;
  await scrollSearchToTop(tester, library);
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
    expect(indexes.every((i) => i >= 0), isTrue, reason: 'Unexpected result');
    for (var i = 1; i < indexes.length; i++) {
      expect(indexes[i], indexes[i - 1] + 1, reason: 'Missing/reordered row');
    }
    observed.addAll(window);
    if (observed.contains(expectedIds[prefixLength - 1])) break;
    // A small drag retains overlap across virtualized windows and page edges.
    final before = controller.offset;
    final rect = tester.getRect(scroll);
    await tester.dragFrom(
      Offset(rect.center.dx, rect.bottom - 120),
      const Offset(0, -200),
    );
    // Ongoing decorations/caret need not settle to validate scrolling.
    for (var frame = 0; frame < 4; frame++) {
      await tester
          .pump(const Duration(milliseconds: 50))
          .timeout(const Duration(seconds: 5));
    }
    stationary = (controller.offset - before).abs() < 1 ? stationary + 1 : 0;
    expect(stationary, lessThan(10), reason: 'Scroll gesture made no progress');
    if (drags % 20 == 0) {
      debugPrint(
        'SEARCH_SCROLL drag=$drags offset=${controller.offset} '
        'observed=${observed.length}',
      );
    }
  }
  expect(drags, lessThan(600), reason: 'Pagination stopped advancing');
  final prefix = expectedIds.take(prefixLength).toList();
  expect(observed.containsAll(prefix), isTrue, reason: 'Skipped prefix rows');
  return {
    'query': 'tion',
    'verifiedPrefixIds': prefix,
    'observedCount': observed.length,
    'dragCount': drags,
    'pageBoundaries': [20, 40, 60],
    'windowOrderAndUniquenessVerified': true,
  };
}

Future<void> scrollSearchToTop(WidgetTester tester, Finder library) async {
  final scroll = tester.widget<CustomScrollView>(
    find.descendant(of: library, matching: find.byType(CustomScrollView)),
  );
  // Search completion can schedule a current-word scroll in a later frame.
  // Let it finish, then verify top position rather than assuming one jump won.
  for (var attempt = 0; attempt < 10; attempt++) {
    scroll.controller!.jumpTo(0);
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

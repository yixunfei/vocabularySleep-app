import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vm_service/vm_service_io.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/review_session_page.dart';
import 'learning_frame_capture.dart';
import 'learning_page_profile_support.dart';
import 'learning_rss_sampler.dart';

const denseReviewContentSha =
    '5e2103c88123702583fcb6eb78012ac493506d0fa341b716b90b8810df7dbffa';

// Keep the widget/WordEntry references inside this short-lived async frame.
Future<Map<String, Object?>> inspectDenseReview(WidgetTester tester) async {
  final review = tester.widget<ReviewSessionPage>(
    find.byType(ReviewSessionPage),
  );
  expect(review.words.length, 50000);
  final digest =
      (await sha256
              .bind(
                Stream<List<int>>.fromIterable(
                  review.words.map(
                    (w) => utf8.encode('${jsonEncode(w.toJsonMap())}\n'),
                  ),
                ),
              )
              .first)
          .toString();
  expect(digest, denseReviewContentSha);
  return {
    'reviewIds': review.words.map((w) => w.id).toList(),
    'reviewFullMapSha256': digest,
    'reviewRawNonempty': review.words
        .where((w) => w.rawContent.isNotEmpty)
        .length,
  };
}

Future<Map<String, Object?>> _sampleHeap() async {
  if (kProfileMode) return {'rssBytes': ProcessInfo.currentRss};
  final uri = (await developer.Service.getInfo()).serverUri;
  if (uri == null) throw StateError('Debug VM is required');
  final service = await vmServiceConnectUri(
    uri.replace(scheme: 'ws', path: '${uri.path}ws').toString(),
  );
  try {
    final id = developer.Service.getIsolateId(Isolate.current)!;
    final profile = await service.getAllocationProfile(id, gc: true);
    const names = {
      'WordEntry',
      'ReviewSessionPage',
      '_ReviewSessionPageState',
      'ReviewPreparationGate',
      'PracticeCollectionsGate',
      'PracticeCollectionsScope',
    };
    final counts = {for (final name in names) name: 0};
    final paths = <Object?>[];
    for (final type in profile.members!) {
      final name = type.classRef?.name;
      if (!names.contains(name)) continue;
      final count = type.instancesCurrent ?? 0;
      counts[name!] = counts[name]! + count;
      if (name == '_ReviewSessionPageState' && count > 0) {
        final instances = await service.getInstances(id, type.classRef!.id!, 3);
        for (final instance in instances.instances!) {
          paths.add(
            (await service.getRetainingPath(id, instance.id!, 60)).toJson(),
          );
        }
      }
    }
    return {
      'heapBytesAfterGc': profile.memoryUsage?.heapUsage,
      'classesAfterGc': counts,
      'retainingPaths': paths,
      'rssBytes': ProcessInfo.currentRss,
    };
  } finally {
    await service.dispose();
  }
}

Future<void> _back(WidgetTester tester) async {
  await tester.pageBack();
  await tester.pump(const Duration(milliseconds: 600));
}

Future<Map<String, Object?>> _cycle(
  WidgetTester tester,
  String title,
  int round,
  LearningFrameCapture frames,
) async {
  final result = <String, Object?>{'round': round};
  final entry = find.byKey(const ValueKey('practice-free-entry'));
  await tester.ensureVisible(entry);
  await frames.stage('round_${round}_free', () async {
    final watch = Stopwatch()..start();
    await tester.tap(entry);
    await profileUntil(
      tester,
      () =>
          find
              .byKey(const ValueKey('practice-collections-ready'))
              .evaluate()
              .length ==
          1,
    );
    result['freeReadyMicros'] = watch.elapsedMicroseconds;
    await tester.pump(const Duration(milliseconds: 400));
  });
  final target = find.text(title);
  await tester.scrollUntilVisible(
    target,
    500,
    scrollable: find.byType(Scrollable).last,
    maxScrolls: 50,
  );
  await frames.stage('round_${round}_review', () async {
    final watch = Stopwatch()..start();
    await tester.tap(target);
    await profileUntil(
      tester,
      () =>
          find
              .byKey(const ValueKey('review-preparation-ready'))
              .evaluate()
              .length ==
          1,
    );
    result['reviewReadyMicros'] = watch.elapsedMicroseconds;
    await tester.pump(const Duration(milliseconds: 400));
  });
  final content = await inspectDenseReview(tester);
  result['fullContentSha256'] = content['reviewFullMapSha256'];
  result['wordCount'] = (content['reviewIds'] as List).length;
  await frames.stage('round_${round}_close', () async {
    await _back(tester);
    await _back(tester);
    expect(find.byType(ReviewSessionPage), findsNothing);
    expect(find.byKey(const ValueKey('practice-free-entry')), findsOneWidget);
  });
  return result;
}

/// Called after initial validation with Review visible; every sample is at home.
Future<void> runDenseReviewRetention(
  WidgetTester tester,
  String title,
  String root,
  int rounds,
) async {
  if (rounds < 1 || rounds > 30) throw ArgumentError.value(rounds);
  await _back(tester);
  await _back(tester);
  final report = <String, Object?>{
    'mode': kProfileMode ? 'profile' : 'debug',
    'requestedRounds': rounds,
    'initialProcessMaxRssBytes': ProcessInfo.maxRss,
    'samples': <Map<String, Object?>>[],
    'heapObservations': <Map<String, Object?>>[],
    'limits':
        'Windows synthetic dense favorites over real 50k words. '
        'Independent 50ms RSS samples are not exact peaks. Debug forced-GC '
        'class retention is separate from Profile timing and device safety.',
  };
  final frames = LearningFrameCapture()..start();
  final rss = await LearningRssSampler.start();
  final heaps = report['heapObservations'] as List<Map<String, Object?>>;
  try {
    heaps.add({'round': 0, ...await _sampleHeap()});
    for (var round = 1; round <= rounds; round++) {
      rss.phase('round_$round');
      (report['samples'] as List).add(
        await _cycle(tester, title, round, frames),
      );
      if (round % 5 == 0 || round == rounds) {
        rss.phase('idle_$round');
        await tester.pump(const Duration(seconds: 1));
        heaps.add({'round': round, ...await _sampleHeap()});
        stdout.writeln('Dense Review retention: $round/$rounds rounds');
      }
    }
    if (!kProfileMode) {
      for (final heap in heaps) {
        expect((heap['classesAfterGc'] as Map)['_ReviewSessionPageState'], 0);
      }
    }
    report['failure'] = null;
  } catch (error) {
    report['failure'] = '$error';
    rethrow;
  } finally {
    report['rssSamples'] = await rss.stop();
    report['processMaxRssBytes'] = ProcessInfo.maxRss;
    frames.stop();
    report.addAll(frames.toJson());
    File(
      '$root/dense-review-retention.json',
    ).writeAsStringSync(jsonEncode(report));
  }
}

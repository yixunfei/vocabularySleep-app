import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:ui' show FramePhase;
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:vocabulary_sleep_app/main_native.dart' as application;
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_performance_trace.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'support/practice_process_sandbox.dart';
import 'support/learning_profile_dataset.dart';
import 'support/learning_page_profile_support.dart';
import 'support/learning_rss_sampler.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets(
    'complete real50k page answer exit and resume profile',
    (tester) async {
      final sandbox = PracticeProcessSandbox.open();
      PathProviderPlatform.instance = sandbox;
      FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
      HttpOverrides.global = ProfileOfflineHttp();
      expect(profileReal50k, isTrue);
      final dataset = await seedProfileDataset(sandbox);
      final errors = FlutterError.onError;
      application.main();
      await profileUntil(
        tester,
        () => find.byType(AppShell).evaluate().isNotEmpty,
      );
      final state = ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      ).read(appStateProvider);
      await profileUntil(tester, () => state.initialized);
      FlutterError.onError = errors;
      final book = state.wordbooks.firstWhere(
        (b) => b.path == profileSourcePath,
      );
      if (state.selectedWordbook?.id != book.id) {
        await state.selectWordbook(book);
      }
      await state.loadSelectedWordbook();
      final words = state.words as IndexedWordEntries;
      expect(words.length, 50000);
      final expectedIds = words.orderedIds;
      final first = words.first.word;
      final second = words[1].word;
      final third = words[2].word;
      final nav = Navigator.of(tester.element(find.byType(AppShell)));
      final stages = <String, int>{};
      final stageIntervals = <Map<String, Object?>>[];
      final frames = <Map<String, Object?>>[];
      var phase = 'baseline';
      void collect(List<FrameTiming> values) {
        final deliveredAt = developer.Timeline.now;
        for (final frame in values) {
          frames.add({
            'phaseAtDelivery': phase,
            'deliveredAtMicros': deliveredAt,
            'frameNumber': frame.frameNumber,
            'timestampsMicros': {
              for (final step in FramePhase.values)
                step.name: frame.timestampInMicroseconds(step),
            },
            'buildMicros': frame.buildDuration.inMicroseconds,
            'rasterMicros': frame.rasterDuration.inMicroseconds,
          });
        }
      }

      final sampler = await LearningRssSampler.start();
      final baselineRss = ProcessInfo.currentRss;
      final baselineHighWater = ProcessInfo.maxRss;
      final captureStartMicros = developer.Timeline.now;
      SchedulerBinding.instance.addTimingsCallback(collect);
      Future<void> stage(String name, Future<void> Function() action) async {
        phase = name;
        sampler.phase(name);
        final watch = Stopwatch()..start();
        final start = developer.Timeline.now;
        try {
          await LearningPerformanceTrace.async('page.$name', action);
          stages[name] = watch.elapsedMicroseconds;
        } finally {
          stageIntervals.add({
            'name': name,
            'startMicros': start,
            'endMicros': developer.Timeline.now,
          });
        }
      }

      String? sessionId;
      List<WordEntry>? recoveredWords;
      Object? failure;
      try {
        await stage('enterFullQueue', () async {
          nav.push(
            MaterialPageRoute<void>(
              builder: (_) => PracticeSessionPage(
                title: 'Full queue profile',
                words: words,
              ),
            ),
          );
          await profileUntil(
            tester,
            () =>
                answerEnabled(tester) && find.text(first).evaluate().isNotEmpty,
          );
        });
        await stage('firstAnswer', () async {
          final button = find.widgetWithText(FilledButton, 'Remembered');
          await tester.ensureVisible(button);
          await tester.tap(button);
          await profileUntil(
            tester,
            () =>
                answerEnabled(tester) &&
                find.text(second).evaluate().isNotEmpty,
          );
          await state.waitForPracticeSubmission();
        });
        final sql = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
        try {
          final row = sql
              .select('SELECT session_id,total,cursor FROM practice_sessions')
              .single;
          sessionId = row['session_id'] as String;
          expect(row['total'], 50000);
          expect(row['cursor'], 1);
          expect(
            sql
                .select(
                  'SELECT word_id FROM practice_session_queue ORDER BY question_index',
                )
                .map((r) => r['word_id']),
            expectedIds,
          );
        } finally {
          sql.dispose();
        }
        await stage('exitAndCloseWriter', () async {
          nav.pop();
          await profileUntil(
            tester,
            () => find.byType(PracticeSessionPage).evaluate().isEmpty,
          );
          await tester.pump(const Duration(milliseconds: 400));
          await state.closePracticePersistence();
        });
        await stage('resumeThroughSavedList', () async {
          final entry = find.byKey(const ValueKey('practice-recovery-entry'));
          await profileUntil(tester, () => entry.evaluate().isNotEmpty);
          await tester.ensureVisible(entry);
          await tester.tap(entry);
          final resume = find.byKey(
            ValueKey('practice-recovery-resume-$sessionId'),
          );
          await profileUntil(tester, () => resume.evaluate().isNotEmpty);
          await tester.ensureVisible(resume);
          await tester.tap(resume);
          await profileUntil(
            tester,
            () =>
                answerEnabled(tester) &&
                find.text(second).evaluate().isNotEmpty,
          );
        });
        final page = tester.widget<PracticeSessionPage>(
          find.byType(PracticeSessionPage),
        );
        expect(page.recoveredSession!.cursor, 1);
        expect(page.words.map((w) => w.id), expectedIds);
        recoveredWords = page.words;
        await stage('secondAnswerAfterResume', () async {
          final button = find.widgetWithText(FilledButton, 'Remembered');
          await tester.ensureVisible(button);
          await tester.tap(button);
          await profileUntil(
            tester,
            () =>
                answerEnabled(tester) && find.text(third).evaluate().isNotEmpty,
          );
          await state.waitForPracticeSubmission();
        });
        await stage('finalExit', () async {
          Navigator.of(tester.element(find.byType(PracticeSessionPage))).pop();
          await profileUntil(
            tester,
            () => find.byType(PracticeSessionPage).evaluate().isEmpty,
          );
          await tester.pump(const Duration(milliseconds: 400));
          await state.closePracticePersistence();
        });
        final verify = sqlite3.open(
          sandbox.databasePath,
          mode: OpenMode.readOnly,
        );
        try {
          expect(
            verify
                .select('SELECT cursor FROM practice_sessions')
                .single['cursor'],
            2,
          );
          expect(
            verify.select('SELECT * FROM practice_answer_receipts'),
            hasLength(2),
          );
          expect(
            verify.select('SELECT * FROM word_memory_events'),
            hasLength(2),
          );
          expect(verify.select('SELECT * FROM practice_writer_lease'), isEmpty);
          expect(
            verify.select('PRAGMA integrity_check').single.values.single,
            'ok',
          );
        } finally {
          verify.dispose();
        }
      } catch (error) {
        failure = '$error';
        rethrow;
      } finally {
        await tester.pump(const Duration(seconds: 1));
        SchedulerBinding.instance.removeTimingsCallback(collect);
        final samples = await sampler.stop();
        await state.closePracticePersistence();
        // Outside frame/RSS/stage capture: validate every recovered field,
        // including raw/source data, against the frozen real50k stream.
        String? recoveredContentSha256;
        if (failure == null && recoveredWords != null) {
          recoveredContentSha256 =
              (await sha256
                      .bind(
                        Stream<List<int>>.fromIterable(
                          recoveredWords.map(
                            (word) => utf8.encode(
                              '${jsonEncode(word.toJsonMap())}\n',
                            ),
                          ),
                        ),
                      )
                      .first)
                  .toString();
        }
        File('${sandbox.root.path}/full-queue-profile.json').writeAsStringSync(
          jsonEncode({
            'dataset': dataset,
            'sessionId': sessionId,
            'rows': 50000,
            'failure': failure,
            'recoveredContentSha256': recoveredContentSha256,
            'stagesMicros': stages,
            'captureStartMicros': captureStartMicros,
            'stageIntervals': stageIntervals,
            'frames': frames,
            'baselineRssBytes': baselineRss,
            'baselineProcessMaxRssBytes': baselineHighWater,
            'endProcessMaxRssBytes': ProcessInfo.maxRss,
            'rssSamples': samples,
            'limitations':
                'Windows Profile single full-queue lifecycle, first two answers only. '
                'RSS sampled every 50ms by independent isolate; not exact peak or Dart heap. '
                'Process high-water includes import/startup. Frames include harness work and '
                'phase labels reflect callback delivery. Raw frame timestamps and Timeline '
                'stage intervals permit independent clock/overlap checks; wall time is separate. '
                'Not Android, IME, TTS or p95 proof.',
          }),
        );
        if (failure == null) {
          expect(
            recoveredContentSha256,
            '5e2103c88123702583fcb6eb78012ac493506d0fa341b716b90b8810df7dbffa',
          );
        }
      }
    },
    skip: Platform.environment['RUN_NATIVE_FULL_QUEUE_PROFILE'] != '1',
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

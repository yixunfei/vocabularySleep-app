// Opt-in current durable runtime benchmark. Not a UI/frame/device benchmark.
import 'dart:convert';
import 'dart:io';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'test_support/app_state_test_doubles.dart';

Map<String, Object?> _stats(List<int> values) {
  final sorted = [...values]..sort();
  return {
    'count': sorted.length,
    'minMicros': sorted.first,
    'p50Micros': sorted[((sorted.length - 1) * .5).round()],
    'p95Micros': sorted[((sorted.length - 1) * .95).round()],
    'maxMicros': sorted.last,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'real 15k durable commit recovery and lifecycle baseline',
    () async {
      final temp = await Directory.systemTemp.createTemp('learning-runtime-');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => temp.path);
      final importer = WordbookImportService();
      final database = AppDatabaseService(importer);
      AppState? state;
      try {
        final file = File('assets/en_zh_15000_wordbook.json');
        final bytes = await file.readAsBytes();
        final payloads = importer.parseJsonText(utf8.decode(bytes));
        expect(payloads.length, 15000);
        await database.init();
        await database.importWordbook(
          sourcePath: 'custom:runtime-profile',
          name: 'runtime-profile',
          entries: payloads,
        );
        final book = database.getWordbooks().firstWhere(
          (b) => b.path == 'custom:runtime-profile',
        );
        final settings = SettingsService(database);
        state = AppState(
          database: database,
          settings: settings,
          playback: TrackingPlaybackService(),
          ambient: StubAmbientService(),
          asr: StubAsrService(),
          focusService: StubFocusService(database, settings: settings),
        );
        await state.selectWordbook(book);
        await state.loadSelectedWordbook();
        final words = state.words;
        expect(words.length, 15000);
        // Deterministic mixed progress distribution; setup excluded from timing.
        for (var i = 0; i < 1500; i++) {
          state.recordPracticeAnswer(entry: words[i], remembered: i % 3 != 0);
        }
        state.flushPendingPersistence();
        final operations = <String, Object?>{};
        final active = state;
        Future<void> measure(
          String name,
          Future<void> Function(int) action,
        ) async {
          for (var i = 0; i < 5; i++) {
            await action(i);
          }
          final samples = <int>[];
          for (var i = 0; i < 25; i++) {
            final watch = Stopwatch()..start();
            await action(i + 5);
            samples.add(watch.elapsedMicroseconds);
          }
          operations[name] = _stats(samples);
        }

        await measure('learningProgressReport', (_) async {
          expect(
            active.learningProgressReport.laneDistribution.totalCount,
            15000,
          );
        });
        await measure('learningDailySchedule', (_) async {
          expect(
            active.learningDailySchedule(newWordQuota: 20).newEntries.length,
            20,
          );
        });
        await measure('learningTodayPlan', (_) async {
          expect(active.learningTodayPlan(), isNotNull);
        });
        await measure('search_contains_first_window', (_) async {
          expect(
            database.searchWordsLite(book.id, query: 'ing', mode: 'all').length,
            greaterThan(0),
          );
        });
        final queue = words.sublist(1600, 1660);
        final view = PracticeSessionPreferences.defaults.toJsonMap();
        PracticeRecoveryContext context(String id) => PracticeRecoveryContext(
          sessionId: id,
          title: 'Profile',
          words: queue,
        );
        final current = context('hot');
        final cold = Stopwatch()..start();
        await active.preparePracticeRecovery(current, view);
        operations['first_worker_backup_prepare'] = _stats([
          cold.elapsedMicroseconds,
        ]);
        var index = 0;
        await measure('durable_answer_through_published_state', (_) async {
          final position = index++;
          final previous = active.practiceTotalReviewed;
          await active.commitPracticeSessionAnswer(
            submission: PracticeSessionSubmission(
              question: PracticeQuestionIdentity(
                sessionId: 'hot',
                index: position,
              ),
              entry: queue[position],
              remembered: position % 2 == 0,
              createdAt: DateTime.now(),
              recoveryView: view,
            ),
            title: 'Profile',
            words: queue,
            recoveryContext: current,
          );
          expect(active.practiceTotalReviewed, previous + 1);
        });
        await measure('recovery_list', (_) async {
          expect(await active.listPracticeRecovery(), isNotEmpty);
        });
        await measure('recovery_read_60_words_30_receipts', (_) async {
          expect((await active.readPracticeRecovery('hot')).cursor, 30);
        });
        // Repeated worker lifecycles, NOT page navigation or process restarts.
        final rss = <int>[];
        final reopen = <int>[];
        for (var round = 0; round < 25; round++) {
          await active.closePracticePersistence();
          final next = context('round-$round');
          final watch = Stopwatch()..start();
          await active.preparePracticeRecovery(next, view);
          reopen.add(watch.elapsedMicroseconds);
          // Complete a short round, preserving the same actual content identity.
          final short = words.sublist(1700 + round * 2, 1702 + round * 2);
          for (var position = 0; position < short.length; position++) {
            await active.commitPracticeSessionAnswer(
              submission: PracticeSessionSubmission(
                question: PracticeQuestionIdentity(
                  sessionId: 'complete-$round',
                  index: position,
                ),
                entry: short[position],
                remembered: true,
                createdAt: DateTime.now(),
              ),
              title: 'Complete',
              words: short,
            );
          }
          await active.closePracticePersistence();
          rss.add(ProcessInfo.currentRss);
        }
        operations['worker_reopen_backup_prepare'] = _stats(reopen);
        final sql = sqlite3.open(database.dbPath);
        Map<String, Object?> integrity;
        try {
          expect(sql.select('PRAGMA integrity_check').first.values.first, 'ok');
          final receipts = sql
              .select('SELECT COUNT(*) AS n FROM practice_answer_receipts')
              .first['n'];
          expect(receipts, 80);
          expect(sql.select('SELECT * FROM practice_writer_lease'), isEmpty);
          expect(sql.select('SELECT * FROM practice_task_outbox'), isEmpty);
          expect(active.practiceSessionHistory.length, 25);
          integrity = {'integrityCheck': 'ok', 'receiptCount': receipts};
        } finally {
          sql.dispose();
        }
        final output = File(
          'build/learning-498/${const String.fromEnvironment('PROFILE_LABEL', defaultValue: 'baseline')}.json',
        );
        output.parent.createSync(recursive: true);
        output.writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert({
            'sourceSha256': sha256.convert(bytes).toString(),
            'sourceBytes': bytes.length,
            'wordCount': words.length,
            'initialTrackedProgress': 1500,
            'platform': Platform.operatingSystem,
            'dart': Platform.version,
            'build': 'flutter-test debug JIT',
            'temperature': '5 warmups; 25 hot samples',
            'errors': 0,
            'cancellations': 0,
            'rssBytesEnd': ProcessInfo.currentRss,
            'workerCycleRssBytes': rss,
            'integrity': integrity,
            'operations': operations,
            'limitations': [
              'No Widget frames, UI confirmation-to-interactive, TTS, cold start or device memory conclusions.',
              'Commit includes preparation, barrier, worker, outbox and AppState publication; no Widget frame.',
              'Cold first sample N=1; reopen N=25 with warm OS cache; RSS is process observation, not retained heap.',
            ],
          }),
        );
      } finally {
        await state?.closePracticePersistence();
        state?.dispose();
        database.dispose();
        await AppLogService.instance.flushForTest();
        AppLogService.instance.resetForTest();
        messenger.setMockMethodCallHandler(channel, null);
        await temp.delete(recursive: true);
      }
    },
    skip: !const bool.fromEnvironment('RUN_DURABLE_PROFILE'),
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

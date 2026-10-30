// Opt-in desktop AppState baseline; no UI/frame/TTS device claims.
import 'dart:convert';
import 'dart:io';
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
    'real 15k AppState answer and derivation baseline',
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
        void measure(String name, void Function(int) action) {
          for (var i = 0; i < 5; i++) {
            action(i);
          }
          final samples = <int>[];
          for (var i = 0; i < 25; i++) {
            final watch = Stopwatch()..start();
            action(i);
            samples.add(watch.elapsedMicroseconds);
          }
          operations[name] = _stats(samples);
        }

        final active = state;
        measure('learningProgressReport', (_) {
          active.learningProgressReport;
        });
        measure('learningDailySchedule', (_) {
          active.learningDailySchedule(newWordQuota: 20);
        });
        measure('recordPracticeAnswer_memory_and_enqueue', (i) {
          active.recordPracticeAnswer(
            entry: words[1500 + i],
            remembered: i % 2 == 0,
          );
        });
        // Each flush sample has one pending answer, no empty-flush samples.
        final flushes = <int>[];
        state.flushPendingPersistence();
        for (var i = 0; i < 25; i++) {
          state.recordPracticeAnswer(entry: words[1600 + i], remembered: true);
          final watch = Stopwatch()..start();
          state.flushPendingPersistence();
          flushes.add(watch.elapsedMicroseconds);
        }
        operations['flush_answer_progress_event_dashboard'] = _stats(flushes);
        final output = File('build/learning-485/runtime-baseline.json');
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
            'operations': operations,
            'limitations': [
              'No Widget frames, UI confirmation-to-interactive, TTS, cold start or device memory conclusions.',
              'Flush uses legacy synchronous persistence; not atomic transaction timing.',
              'Answer samples accumulate pending writes; flush samples each have one answer.',
            ],
          }),
        );
      } finally {
        state?.dispose();
        database.dispose();
        messenger.setMockMethodCallHandler(channel, null);
        await temp.delete(recursive: true);
      }
    },
    skip: !const bool.fromEnvironment('RUN_LEARNING_PROFILE'),
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

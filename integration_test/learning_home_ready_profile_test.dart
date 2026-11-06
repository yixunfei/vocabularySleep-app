import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:vocabulary_sleep_app/main_native.dart' as application;
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'support/practice_process_sandbox.dart';
import 'support/learning_profile_dataset.dart';
import 'support/learning_page_profile_support.dart';
import 'support/learning_frame_capture.dart';

import 'support/home_ready_capture.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets(
    'real50k loaded home readiness',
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
      await profileUntil(
        tester,
        () => homeButtonReady(tester, 'practice-today-start'),
      );
      final summary = tester
          .widget<Text>(homeControl('practice-today-summary'))
          .data!;
      expect(summary, isNotEmpty);
      final capture = LearningFrameCapture()..start();
      final samples = <Map<String, Object?>>[];
      final warmup = <Map<String, Object?>>[];
      final version = state.wordsVersion;
      final revision = state.practiceRevisionListenable.value;
      final initialRetained = words.retainedWordCount;
      Object? failure;
      try {
        await captureHomeRound(
          tester: tester,
          state: state,
          capture: capture,
          prefix: 'warmup',
          summary: summary,
          samples: warmup,
        );
        for (var i = 0; i < 25; i++) {
          await captureHomeRound(
            tester: tester,
            state: state,
            capture: capture,
            prefix: 'repeat-$i',
            summary: summary,
            samples: samples,
          );
        }
        expect(state.wordsVersion, version);
        expect(state.practiceRevisionListenable.value, revision);
        final sql = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
        try {
          expect(
            sql.select('SELECT count(*) n FROM words WHERE wordbook_id=?', [
              book.id,
            ]).single['n'],
            50000,
          );
          expect(
            sql.select('SELECT count(*) n FROM word_memory_events').single['n'],
            0,
          );
          expect(
            sql.select('PRAGMA integrity_check').single.values.single,
            'ok',
          );
        } finally {
          sql.dispose();
        }
      } catch (error) {
        failure = '$error';
        rethrow;
      } finally {
        await tester.pump(const Duration(seconds: 1));
        capture.stop();
        File('${sandbox.root.path}/home-ready-profile.json').writeAsStringSync(
          jsonEncode({
            ...dataset,
            ...capture.toJson(),
            'failure': failure,
            if (failure != null)
              'failureState': {
                'initialized': state.initialized,
                'busy': state.busy,
                'loaded': state.selectedWordbookLoaded,
                'version': state.wordsVersion,
                'lifecycle': '${tester.binding.lifecycleState}',
                'visibleTexts': find
                    .byType(Text)
                    .hitTestable()
                    .evaluate()
                    .map((e) => (e.widget as Text).data)
                    .whereType<String>()
                    .toList(),
              },
            'bookId': book.id,
            'wordsVersion': version,
            'practiceRevision': revision,
            'summaryText': summary,
            'samples': samples,
            'warmup': warmup,
            'initialRetainedWords': initialRetained,
            'finalRetainedWords': words.retainedWordCount,
            'viewport': {
              'width': tester.view.physicalSize.width,
              'height': tester.view.physicalSize.height,
              'pixelRatio': tester.view.devicePixelRatio,
            },
            'limits':
                'Loaded same wordbook, one warmup pair then25 repeat pairs. No cross-page plan-result cache claim. Actual taps; enabled/hit-testable primary action and matching rendered summary. No scrolling to rescue primary controls. 16ms polling upper bound. Not cold startup, full recovery or physical device.',
          }),
        );
      }
    },
    skip: Platform.environment['RUN_HOME_READY_PROFILE'] != '1',
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

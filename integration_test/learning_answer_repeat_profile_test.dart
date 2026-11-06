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
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'support/practice_process_sandbox.dart';
import 'support/learning_profile_dataset.dart';
import 'support/learning_page_profile_support.dart';
import 'support/learning_frame_capture.dart';
import 'support/answer_repeat_capture.dart';
import 'support/objective_repeat_capture.dart';
import 'support/mixed_repeat_capture.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets(
    'real50k consecutive answer readiness and durable receipts',
    (tester) async {
      final sandbox = PracticeProcessSandbox.open();
      PathProviderPlatform.instance = sandbox;
      FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
      HttpOverrides.global = ProfileOfflineHttp();
      expect(profileReal50k, isTrue);
      final requestedType =
          Platform.environment['PROFILE_QUESTION_TYPE'] ?? 'flashcard';
      expect([
        'flashcard',
        'meaning_choice',
        'spelling',
        'mixed',
      ], contains(requestedType));
      final objectiveMode = requestedType != 'flashcard';
      final spelling = requestedType == 'spelling';
      final mixed = requestedType == 'mixed';
      if (spelling || mixed) {
        // Profile needs the actual client ID; the Debug-only -1 shortcut is ignored.
        tester.testTextInput.register();
        addTearDown(tester.testTextInput.unregister);
      }
      final dataset = await seedProfileDataset(sandbox, allowMixed: mixed);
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
      final sql = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
      final targets = sql.select(
        'SELECT id,word,meaning,primary_gloss FROM words WHERE wordbook_id=? '
        'ORDER BY sort_index,id LIMIT 101',
        [book.id],
      ).toList();
      expect(targets, hasLength(101));
      final capture = LearningFrameCapture()..start();
      final samples = <Map<String, Object?>>[];
      final initialRetained = words.retainedWordCount;
      Object? failure;
      try {
        final nav = Navigator.of(tester.element(find.byType(AppShell)));
        await capture.stage('entry', () async {
          nav.push(
            MaterialPageRoute<void>(
              builder: (_) => PracticeSessionPage(
                title: 'Repeated answer profile',
                words: words,
              ),
            ),
          );
          await profileUntil(
            tester,
            () => mixed
                ? mixedReady(tester, targets.first, 0)
                : spelling
                ? spellingReady(tester, targets.first)
                : (objectiveMode
                          ? meaningReady(tester, targets.first)
                          : answerEnabled(tester)) &&
                      find
                          .text(targets.first['word'] as String)
                          .hitTestable()
                          .evaluate()
                          .isNotEmpty,
          );
        });
        if (mixed) {
          await captureRepeatedMixed(
            tester: tester,
            state: state,
            sql: sql,
            capture: capture,
            targets: targets,
            samples: samples,
          );
        } else if (objectiveMode) {
          await captureRepeatedObjectives(
            tester: tester,
            state: state,
            sql: sql,
            capture: capture,
            targets: targets,
            samples: samples,
            spelling: spelling,
          );
        } else {
          await captureRepeatedAnswers(
            tester: tester,
            state: state,
            sql: sql,
            capture: capture,
            targets: targets,
            samples: samples,
          );
        }
        await capture.stage('exit', () async {
          nav.pop();
          await profileUntil(
            tester,
            () => find.byType(PracticeSessionPage).evaluate().isEmpty,
          );
          await tester.pump(const Duration(milliseconds: 400));
          await state.closePracticePersistence();
        });
        expect(
          sql.select('SELECT cursor FROM practice_sessions').single['cursor'],
          100,
        );
        expect(
          sql.select('SELECT count(*) n FROM word_memory_events').single['n'],
          100,
        );
        expect(sql.select('SELECT owner FROM practice_writer_lease'), isEmpty);
      } catch (error) {
        failure = '$error';
        rethrow;
      } finally {
        await tester.pump(const Duration(seconds: 1));
        capture.stop();
        if ((spelling || mixed) &&
            !(tester.binding.focusedEditable?.mounted ?? false)) {
          tester.binding.focusedEditable = null;
        }
        await state.closePracticePersistence();
        sql.dispose();
        File(
          '${sandbox.root.path}/answer-repeat-profile.json',
        ).writeAsStringSync(
          jsonEncode({
            ...dataset,
            ...capture.toJson(),
            'failure': failure,
            'questionType': requestedType,
            'samples': samples,
            'expectedCount': 100,
            'initialRetainedWords': initialRetained,
            'finalRetainedWords': words.retainedWordCount,
            'viewport': {
              'width': tester.view.physicalSize.width,
              'height': tester.view.physicalSize.height,
              'pixelRatio': tester.view.devicePixelRatio,
            },
            'limits':
                'Windows Profile, English, feedback dialog disabled, first 100 '
                'consecutive answers in one full50k session. All samples including first retained. '
                'SQL checks outside timing; pre-tap ensureVisible outside timing, objective post-response '
                'ensureVisible inside timing. Readiness requires next identity rendered and enabled '
                'control hit-testability. Spelling text input occurs outside timing; next field is empty/enabled. 16ms polling gives an observation upper bound. '
                'Submission wait return is not exact commit time. No other-type/device/p95 population claim.',
          }),
        );
      }
    },
    skip: Platform.environment['RUN_ANSWER_REPEAT_PROFILE'] != '1',
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

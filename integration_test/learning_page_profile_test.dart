import 'dart:convert';
import 'dart:io';
import 'dart:ui' show FramePhase;
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_performance_trace.dart';
import 'package:vocabulary_sleep_app/main_native.dart' as application;
import 'package:vocabulary_sleep_app/src/models/app_home_tab.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'support/practice_process_sandbox.dart';
import 'support/learning_page_profile_support.dart';
import 'support/learning_objective_profile.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'real 15k native practice page lifecycle profile',
    (tester) async {
      final questionType = profileQuestionType();
      if (questionType == PracticeQuestionType.spelling) {
        // Profile ignores the Debug-only client -1 shortcut; register the test
        // input channel so enterText sends the actual current client ID.
        tester.testTextInput.register();
        addTearDown(tester.testTextInput.unregister);
      }
      final objective = questionType != PracticeQuestionType.flashcard;
      final expectedReceipts = objective ? 90 : 60;
      final sandbox = PracticeProcessSandbox.open();
      PathProviderPlatform.instance = sandbox;
      FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
      HttpOverrides.global = ProfileOfflineHttp();
      debugProfileBuildsEnabledUserWidgets = LearningPerformanceTrace.enabled;
      final sourceHash = await seed(sandbox);
      final startup = Stopwatch()..start();
      final testErrorHandler = FlutterError.onError;
      application.main();
      await profileUntil(
        tester,
        () => find.byType(AppShell).evaluate().isNotEmpty,
      );
      final state = ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      ).read(appStateProvider);
      await profileUntil(tester, () => state.initialized);
      FlutterError.onError = testErrorHandler;
      final startupMicros = startup.elapsedMicroseconds;
      await state.selectWordbook(
        state.wordbooks.firstWhere((b) => b.path == 'custom:page-profile'),
      );
      await state.loadSelectedWordbook();
      expect(state.words.length, 15000);
      // Keep data shape comparable to PLAN_498; setup is outside measurement.
      for (var i = 0; i < 1500; i++) {
        state.recordPracticeAnswer(
          entry: state.words[i],
          remembered: i % 3 != 0,
        );
      }
      state.flushPendingPersistence();
      await tester.pump(const Duration(seconds: 1));
      final heap = <Map<String, Object?>>[await samplePageHeap()];
      final enters = <int>[],
          answers = <int>[],
          exits = <int>[],
          judgments = <int>[];
      final frames = <FrameTiming>[];
      void collect(List<FrameTiming> value) => frames.addAll(value);
      SchedulerBinding.instance.addTimingsCallback(collect);
      try {
        for (var round = 0; round < 30; round++) {
          if (Platform.environment['PROFILE_COLD_CYCLES'] == '1') {
            await state.closePracticePersistence();
          }
          final sample = await LearningPerformanceTrace.async(
            'page.round',
            () async {
              if (objective) {
                return runObjectiveProfileRound(
                  tester,
                  state,
                  round,
                  questionType,
                );
              }
              final row = await runProfileRound(tester, state, round);
              return (row.$1, row.$2, row.$3, 0);
            },
          );
          if (round >= 5) {
            enters.add(sample.$1);
            answers.add(sample.$2);
            exits.add(sample.$3);
            if (objective) judgments.add(sample.$4);
          }
          if ([4, 14, 24, 29].contains(round)) {
            await state.waitForPracticeSubmission();
            heap.add({'rounds': round + 1, ...await samplePageHeap()});
          }
        }
        await state.closePracticePersistence();
        await tester.pump(const Duration(seconds: 1));
        if (questionType == PracticeQuestionType.spelling) {
          heap.add({
            'closedBeforeInputHandoff': true,
            ...await samplePageHeap(),
          });
          handOffProfileTextInput(tester.view.viewId);
          await tester.pump(const Duration(milliseconds: 16));
        }
        heap.add({
          'closed': true,
          'inputHandoff': questionType == PracticeQuestionType.spelling,
          ...await samplePageHeap(inspectRetainers: true),
        });
        if (!kProfileMode) expect(heap.last['practiceWorkers'], 0);
        final db = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
        try {
          expect(
            db
                .select('SELECT COUNT(*) n FROM practice_answer_receipts')
                .single['n'],
            expectedReceipts,
          );
          final receipts = db.select(
            'SELECT payload FROM practice_answer_receipts',
          );
          for (final row in receipts) {
            final payload = jsonDecode(row['payload'] as String) as Map;
            expect(payload['questionType'], questionType.storageValue);
            expect(payload['objectiveCorrect'], objective ? true : null);
          }
          expect(state.practiceSessionHistory, hasLength(30));
          expect(db.select('SELECT * FROM practice_task_outbox'), isEmpty);
          expect(db.select('SELECT * FROM practice_writer_lease'), isEmpty);
          expect(
            db.select('PRAGMA integrity_check').single.values.single,
            'ok',
          );
        } finally {
          db.dispose();
        }
        final output = {
          'sourceSha256': sourceHash,
          'wordCount': 15000,
          'questionType': questionType.storageValue,
          'wordsPerRound': objective ? 3 : 2,
          if (objective) 'answerToJudgment': profileStats(judgments),
          'initialProgress': 1500,
          'platform': Platform.operatingSystem,
          'dart': Platform.version,
          'build': kProfileMode
              ? 'Windows native Profile integration target'
              : 'Windows native Debug integration target',
          'startupToInitializedMicros': startupMicros,
          'pageEnterReady': profileStats(enters),
          'answerToNextInteractive': profileStats(answers),
          'pageExitIncluding400msSettle': profileStats(exits),
          'allFrameBuild': profileStats(
            frames.map((f) => f.buildDuration.inMicroseconds).toList(),
          ),
          'allFrameRaster': profileStats(
            frames.map((f) => f.rasterDuration.inMicroseconds).toList(),
          ),
          'heapObservations': heap,
          'coldCycles': Platform.environment['PROFILE_COLD_CYCLES'] == '1',
          'frames': frames
              .map(
                (f) => {
                  'number': f.frameNumber,
                  'buildStart': f.timestampInMicroseconds(
                    FramePhase.buildStart,
                  ),
                  'buildEnd': f.timestampInMicroseconds(FramePhase.buildFinish),
                  'buildMicros': f.buildDuration.inMicroseconds,
                  'rasterMicros': f.rasterDuration.inMicroseconds,
                },
              )
              .toList(),
          'receipts': expectedReceipts,
          'history': 30,
          'errors': 0,
          'cancellations': 0,
          'limitations': [
            'Native timings include tester polling and forced frames; not Android device evidence.',
            'Frame aggregate includes warmup/navigation/answer/settle; not per-action frame latency.',
            'GC class count is targeted retention evidence, not whole heap leak proof.',
            'Routes pushed by harness; actual answer buttons clicked. No TTS hardware.',
          ],
        };
        File(
          '${sandbox.root.path}/page-profile.json',
        ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(output));
        if (!kProfileMode) expect(heap.last['pageStatesAfterGc'], 0);
      } finally {
        SchedulerBinding.instance.removeTimingsCallback(collect);
        await state.closePracticePersistence();
      }
    },
    skip: Platform.environment['RUN_NATIVE_PAGE_PROFILE'] != '1',
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

Future<String> seed(PracticeProcessSandbox sandbox) async {
  if (File(sandbox.databasePath).existsSync()) {
    throw StateError('Refusing existing DB');
  }
  final bytes = await rootBundle.load('assets/en_zh_15000_wordbook.json');
  final data = bytes.buffer.asUint8List(
    bytes.offsetInBytes,
    bytes.lengthInBytes,
  );
  final importer = WordbookImportService();
  final entries = importer.parseJsonText(utf8.decode(data));
  expect(entries.length, 15000);
  final database = AppDatabaseService(importer);
  await database.init();
  try {
    final settings = SettingsService(database);
    settings.saveUiLanguage('en');
    settings.saveStartupPage(AppHomeTab.practice);
    settings.saveFirstRunSetupCompleted(true);
    settings.saveStartupTodoPromptEnabled(false);
    settings.saveRemoteResourcePrewarmCompleted(true);
    settings.saveWeatherEnabled(false);
    settings.savePracticeDashboard(
      PracticeDashboardState(
        sessionPrefs: PracticeSessionPreferences(
          defaultQuestionType: profileQuestionType(),
          showAnswerFeedbackDialog: false,
        ),
      ),
    );
    await database.importWordbook(
      sourcePath: 'custom:page-profile',
      name: 'Profile',
      entries: entries,
    );
  } finally {
    database.dispose();
  }
  return sha256.convert(data).toString();
}

// Keep Finder caches out of the sampling frame: they retain their last Elements
// even after the route is disposed. GC must run after this stack frame returns.
Future<(int, int, int)> runProfileRound(
  WidgetTester tester,
  AppState state,
  int round,
) async {
  final words = state.words.sublist(1600 + round * 2, 1602 + round * 2);
  final nav = Navigator.of(
    tester.element(find.byKey(const ValueKey('practice-free-entry'))),
  );
  final enter = Stopwatch()..start();
  nav.push(
    MaterialPageRoute<void>(
      builder: (_) => PracticeSessionPage(title: 'Profile', words: words),
    ),
  );
  await profileUntil(
    tester,
    () =>
        answerEnabled(tester) &&
        find.text(words.first.word).evaluate().isNotEmpty,
  );
  await state.waitForPracticeSubmission();
  await tester.pump(const Duration(milliseconds: 16));
  final enterMicros = enter.elapsedMicroseconds;
  final button = find.widgetWithText(FilledButton, 'Remembered');
  await tester.ensureVisible(button);
  await tester.pump(const Duration(milliseconds: 16));
  final answer = Stopwatch()..start();
  await tester.tap(button);
  await profileUntil(
    tester,
    () =>
        find.text(words.last.word).evaluate().isNotEmpty &&
        answerEnabled(tester),
  );
  await tester.pump(const Duration(milliseconds: 16));
  final answerMicros = answer.elapsedMicroseconds;
  await tester.ensureVisible(button);
  await tester.tap(button);
  await profileUntil(
    tester,
    () => find
        .byKey(const ValueKey('practice-session-result'))
        .evaluate()
        .isNotEmpty,
  );
  expect(state.practiceSessionHistory.length, round + 1);
  final exit = Stopwatch()..start();
  nav.pop();
  await profileUntil(
    tester,
    () => find.byType(PracticeSessionPage).evaluate().isEmpty,
  );
  await tester.pump(const Duration(milliseconds: 400));
  return (enterMicros, answerMicros, exit.elapsedMicroseconds);
}

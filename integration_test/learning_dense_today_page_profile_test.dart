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
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'support/practice_process_sandbox.dart';
import 'support/learning_profile_dataset.dart';
import 'support/learning_page_profile_support.dart';
import 'support/learning_dense_today_fixture.dart';
import 'support/learning_frame_capture.dart';

final _start = find.byKey(const ValueKey('practice-today-start'));
bool _ready(WidgetTester tester) =>
    _start.evaluate().length == 1 &&
    tester.widget<FilledButton>(_start).onPressed != null;

Future<List<int>> _samplePlans(AppState state, List<int> expected) async {
  final samples = <int>[];
  for (var i = 0; i < 31; i++) {
    final watch = Stopwatch()..start();
    final plan = (await state.learningTodayPlanAsync())!;
    watch.stop();
    expect(plan.queue.map((w) => w.id), expected);
    expect(plan.due, hasLength(100));
    expect(plan.fresh, isEmpty);
    expect(plan.overflowCount, 49900);
    expect(plan.newCompleted, 0);
    expect(plan.reviewCompleted, 0);
    samples.add(watch.elapsedMicroseconds);
  }
  return samples;
}

Future<void> _returnCycles(
  WidgetTester tester,
  NavigatorState nav,
  LearningFrameCapture capture,
) async {
  for (var i = 0; i < 30; i++) {
    nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pump(const Duration(milliseconds: 400));
    await capture.stage('return_$i', () async {
      nav.pop();
      await tester.pump(const Duration(milliseconds: 400));
      await profileUntil(tester, () => _ready(tester));
    });
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets(
    'dense real50k today page and launched queue',
    (tester) async {
      final sandbox = PracticeProcessSandbox.open();
      PathProviderPlatform.instance = sandbox;
      FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
      HttpOverrides.global = ProfileOfflineHttp();
      expect(profileReal50k, true);
      final dataset = await seedProfileDataset(sandbox);
      final fixture = seedDenseTodayProgress(sandbox);
      final expected = (fixture['expectedQueueIds'] as List).cast<int>();
      final capture = LearningFrameCapture()..start();
      final report = <String, Object?>{'dataset': dataset, 'fixture': fixture};
      AppState? state;
      Object? failure;
      final errors = FlutterError.onError;
      try {
        await capture.stage('launchApp', () async {
          application.main();
          await profileUntil(
            tester,
            () => find.byType(AppShell).evaluate().isNotEmpty,
          );
          state = ProviderScope.containerOf(
            tester.element(find.byType(AppShell)),
          ).read(appStateProvider);
          await profileUntil(tester, () => state!.initialized);
        });
        FlutterError.onError = errors;
        final appState = state!;
        final book = appState.wordbooks.firstWhere(
          (b) => b.id == fixture['wordbookId'],
        );
        await capture.stage('selectDenseBook', () async {
          if (appState.selectedWordbook?.id != book.id) {
            await appState.selectWordbook(book);
          }
          await appState.loadSelectedWordbook();
          await profileUntil(tester, () => _ready(tester));
          await tester.pump(const Duration(milliseconds: 100));
        });
        final summary = tester
            .widget<Text>(find.byKey(const ValueKey('practice-today-summary')))
            .data;
        report['visibleSummary'] = summary;
        report['preparationMode'] = 'AppState async isolate';
        await capture.stage('directFunctionSamples', () async {
          final samples = await _samplePlans(appState, expected);
          report['firstFunctionCallMicros'] = samples.first;
          report['functionSamplesMicros'] = samples;
          report['warmFunctionStats'] = profileStats(samples.skip(6).toList());
        });
        final nav = Navigator.of(tester.element(find.byType(AppShell)));
        await _returnCycles(tester, nav, capture);
        await capture.stage('startTodayQueue', () async {
          await tester.ensureVisible(_start);
          await tester.tap(_start);
          await profileUntil(tester, () => answerEnabled(tester));
        });
        final page = tester.widget<PracticeSessionPage>(
          find.byType(PracticeSessionPage),
        );
        expect(page.words.map((w) => w.id), expected);
        final sql = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
        try {
          expect(
            sql
                .select('SELECT cursor,total FROM practice_sessions')
                .single
                .values
                .toList(),
            [0, 100],
          );
          expect(
            sql
                .select(
                  'SELECT word_id FROM practice_session_queue ORDER BY question_index',
                )
                .map((r) => r['word_id']),
            expected,
          );
          expect(sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
          expect(sql.select('SELECT * FROM word_memory_events'), isEmpty);
        } finally {
          sql.dispose();
        }
        nav.pop();
        await tester.pump(const Duration(milliseconds: 400));
      } catch (error) {
        failure = '$error';
        rethrow;
      } finally {
        FlutterError.onError = errors;
        await tester.pump(const Duration(seconds: 1));
        capture.stop();
        await state?.closePracticePersistence();
        report.addAll(capture.toJson());
        report['failure'] = failure;
        report['limitations'] =
            'Real words, synthetic due progress. First +5 warmup +25 function '
            'calls measure asynchronous end-to-end preparation, not CPU time. Return stages include 400ms '
            'animation waits; first5 warmup, last25 measured. No CPU/Timeline capture. '
            'Frame timestamps use PLAN572-validated engine/VM clock; no per-run trace match. '
            'Single Windows Profile run, no device/IME/TTS or heap proof.';
        File(
          '${sandbox.root.path}/dense-today-profile.json',
        ).writeAsStringSync(jsonEncode(report));
      }
    },
    skip: Platform.environment['RUN_DENSE_TODAY_PROFILE'] != '1',
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

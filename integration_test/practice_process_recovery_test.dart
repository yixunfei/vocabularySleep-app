import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/main_native.dart' as application;
import 'package:vocabulary_sleep_app/src/models/app_home_tab.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_review_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_notebook_page.dart';

import 'support/practice_process_sandbox.dart';
part 'practice_quality_process_cases.dart';
part 'practice_result_process_cases.dart';
part 'practice_lock_process_case.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final phase = practiceProcessSetting('PRACTICE_PROCESS_TEST_PHASE');
  if (practiceProcessSetting('PRACTICE_PROCESS_TEST_QUALITY') == '1') {
    _registerQualityProcessCase(phase);
    return;
  }
  testWidgets(
    'actual app restarts with its saved practice',
    (tester) async {
      final sandbox = PracticeProcessSandbox.open();
      PathProviderPlatform.instance = sandbox;
      FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
      HttpOverrides.global = OfflineProcessHttpOverrides();
      if (['first', 'fault', 'lock', 'backup'].contains(phase)) {
        await _createFixture(sandbox);
      }

      // Calls the production entry, bootstrap, dependencies, AppShell and pages.
      final testErrorHandler = FlutterError.onError;
      application.main();
      await _until(tester, () => find.byType(AppShell).evaluate().isNotEmpty);
      final state = ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      ).read(appStateProvider);
      await _until(tester, () => state.initialized);
      FlutterError.onError = testErrorHandler;
      expect(state.initialized, isTrue, reason: state.error);
      if (practiceProcessSetting('PRACTICE_PROCESS_TEST_SCENARIO') ==
              'backup' &&
          phase != 'backup') {
        expect(state.learningGoal?.targetWordCount, 7);
      }
      if (['first', 'fault', 'lock', 'backup'].contains(phase)) {
        final book = state.wordbooks.firstWhere(
          (b) => b.path == 'custom:process-test',
        );
        await state.selectWordbook(book);
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('practice-free-entry')),
        );
        await _until(
          tester,
          () => find.text('7-word warmup').evaluate().isNotEmpty,
        );
        await _tapVisible(tester, find.text('7-word warmup'));
        await _until(
          tester,
          () => find.byType(PracticeSessionPage).evaluate().isNotEmpty,
        );
        final page = tester.widget<PracticeSessionPage>(
          find.byType(PracticeSessionPage),
        );
        expect(page.words.map((w) => w.word), ['alpha', 'beta']);
        if (phase == 'fault') {
          await _until(tester, () => _cursor(sandbox.databasePath) == 0);
          await _faultGate(tester, sandbox);
        }
        if (phase == 'lock') {
          await _answerWithLock(tester, sandbox);
        } else {
          await _tapPracticeAnswer(tester, 'Not yet');
        }
        await _until(tester, () => _cursor(sandbox.databasePath) == 1);
        await _until(tester, () => find.text('beta').evaluate().isNotEmpty);
        final row = _read(sandbox.databasePath);
        expect(row['receipts'], 1);
        expect(row['events'], 1);
        expect(row['tasks'], 1);
        expect(row['outbox'], 0);
        if (phase == 'backup') {
          await _restoreSavedBackup(tester, sandbox, state);
        }
        await _markAndWait(
          sandbox,
          phase == 'lock' || phase == 'backup' ? phase! : 'first',
          _read(sandbox.databasePath),
        );
      } else if (phase == 'second' ||
          phase == 'verify' ||
          phase == 'fault-verify' ||
          phase == 'fault-final' ||
          phase == 'fault-final-verify') {
        if (phase == 'fault-verify') {
          await _verifyFault(tester, sandbox, state);
          return;
        }
        final first =
            jsonDecode(
                  File(
                    p.join(sandbox.root.path, 'first.json'),
                  ).readAsStringSync(),
                )
                as Map;
        final id = first['session_id'] as String;
        await _until(
          tester,
          () => find
              .byKey(const ValueKey('practice-recovery-entry'))
              .evaluate()
              .isNotEmpty,
        );
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('practice-recovery-entry')),
        );
        final resume = find.byKey(ValueKey('practice-recovery-resume-$id'));
        await _until(tester, () => resume.evaluate().isNotEmpty);
        await _tapVisible(tester, resume);
        await _until(
          tester,
          () => find.byType(PracticeSessionPage).evaluate().isNotEmpty,
        );
        final page = tester.widget<PracticeSessionPage>(
          find.byType(PracticeSessionPage),
        );
        final answering = phase == 'second' || phase == 'fault-final';
        expect(page.recoveredSession!.cursor, answering ? 1 : 2);
        expect(page.words.map((w) => w.word), ['alpha', 'beta']);
        if (answering) {
          expect(find.text('beta'), findsWidgets);
          if (phase == 'fault-final') await _faultGate(tester, sandbox);
          await _tapPracticeAnswer(tester, 'Remembered');
          await _until(
            tester,
            () => find
                .byKey(const ValueKey('practice-session-result'))
                .evaluate()
                .isNotEmpty,
          );
        } else {
          expect(
            find.byKey(const ValueKey('practice-session-result')),
            findsOneWidget,
          );
        }
        final row = _read(sandbox.databasePath);
        expect(row['cursor'], 2);
        expect(row['receipts'], 2);
        expect(row['events'], 2);
        expect(row['tasks'], 1);
        expect(row['outbox'], 0);
        expect(state.practiceTodaySessions, 1);
        expect(state.practiceTodayReviewed, 2);
        expect(state.practiceSessionHistory, hasLength(1));
        if (phase == 'second' || phase == 'fault-final') {
          await _markAndWait(sandbox, 'second', row);
        }
        _writeMarker(sandbox, phase!, row);
        if (Platform.isAndroid &&
            (phase == 'verify' || phase == 'fault-final-verify')) {
          await _until(
            tester,
            () => File(
              p.join(sandbox.root.path, 'evidence-collected'),
            ).existsSync(),
          );
        }
      } else {
        fail('Unknown test phase: $phase');
      }
    },
    skip: phase == null,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

Future<void> _createFixture(PracticeProcessSandbox sandbox) async {
  if (File(sandbox.databasePath).existsSync()) {
    throw StateError('Refusing to seed an existing database');
  }
  final database = AppDatabaseService(WordbookImportService());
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
          autoAddWeakWordsToTask: true,
          showAnswerFeedbackDialog:
              practiceProcessSetting('PRACTICE_PROCESS_TEST_QUALITY') == '1',
        ),
      ),
    );
    await database.importWordbook(
      sourcePath: 'custom:process-test',
      name: 'Process test',
      entries: [
        const WordEntryPayload(
          word: 'alpha',
          primaryGloss: 'first',
          fields: [],
        ),
        const WordEntryPayload(
          word: 'beta',
          primaryGloss: 'second',
          fields: [],
        ),
        if (practiceProcessSetting('PRACTICE_PROCESS_TEST_QUALITY') == '1') ...[
          const WordEntryPayload(
            word: 'gamma',
            primaryGloss: 'third',
            fields: [],
          ),
          const WordEntryPayload(
            word: 'delta',
            primaryGloss: 'fourth',
            fields: [],
          ),
        ],
      ],
    );
  } finally {
    database.dispose();
  }
}

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 300; i++) {
    if (ready()) return;
    await tester.pump(const Duration(milliseconds: 100));
  }
  fail('Timed out waiting for application state or page');
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await _until(tester, () => finder.evaluate().isNotEmpty);
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _tapPracticeAnswer(WidgetTester tester, String label) async {
  final finder = find.text(label);
  // Narrow screens lazily build the answer controls below the first viewport.
  await tester.scrollUntilVisible(
    finder,
    250,
    scrollable: find
        .descendant(
          of: find.byType(PracticeSessionPage),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await _tapVisible(tester, finder);
}

Future<void> _answerWithLock(
  WidgetTester tester,
  PracticeProcessSandbox sandbox,
) async {
  await _until(tester, () => _cursor(sandbox.databasePath) == 0);
  await _until(tester, () {
    final db = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
    try {
      return db
              .select('SELECT COUNT(*) AS n FROM practice_writer_lease')
              .single['n'] ==
          0;
    } finally {
      db.dispose();
    }
  });
  final lock = sqlite3.open(sandbox.databasePath, mode: OpenMode.readWrite);
  try {
    lock.execute('BEGIN IMMEDIATE');
    await _tapPracticeAnswer(tester, 'Not yet');
    await _until(tester, () => find.text('Retry save').evaluate().isNotEmpty);
    expect(_cursor(sandbox.databasePath), 0);
    expect(find.text('alpha'), findsWidgets);
  } finally {
    lock.execute('ROLLBACK');
    lock.dispose();
  }
  await _tapVisible(tester, find.text('Retry save'));
}

Future<void> _restoreSavedBackup(
  WidgetTester tester,
  PracticeProcessSandbox sandbox,
  AppState state,
) async {
  LearningGoal goal(int count) => LearningGoal(
    targetWordCount: count,
    createdAt: DateTime(2026, 1, 1),
    deadline: DateTime(2027, 1, 1),
  );
  state.saveLearningGoal(goal(7));
  await state.closePracticePersistence();
  final database = AppDatabaseService(WordbookImportService());
  await database.init();
  late final String backupPath;
  try {
    backupPath = await database.createSafetyBackup(reason: 'process_test');
  } finally {
    database.dispose();
  }
  state.saveLearningGoal(goal(12));
  await _tapPracticeAnswer(tester, 'Remembered');
  await _until(
    tester,
    () => find
        .byKey(const ValueKey('practice-session-result'))
        .evaluate()
        .isNotEmpty,
  );
  expect(_cursor(sandbox.databasePath), 2);
  expect(state.practiceSessionHistory, hasLength(1));
  Navigator.of(tester.element(find.byType(PracticeSessionPage))).pop();
  await _until(
    tester,
    () => find.byType(PracticeSessionPage).evaluate().isEmpty,
  );
  final backup = (await state.listDatabaseBackups()).singleWhere(
    (b) => b.path == backupPath,
  );
  final restored = await state.restoreDatabaseBackup(backup);
  expect(restored, isTrue, reason: state.error);
  expect(_cursor(sandbox.databasePath), 1);
  expect(state.practiceTodaySessions, 1);
  expect(state.practiceTodayReviewed, 1);
  expect(state.practiceSessionHistory, isEmpty);
  expect(state.learningGoal?.targetWordCount, 7);
  // The current hub exposes goal progress in its progress subpage, not in the
  // free-practice page to which the completed session returned.
  await _tapVisible(tester, find.byType(BackButton).hitTestable().last);
  await _until(
    tester,
    () => find.byKey(const ValueKey('practice-home')).evaluate().isNotEmpty,
  );
  final progressEntry = find.byKey(const ValueKey('practice-progress-entry'));
  await tester.scrollUntilVisible(
    progressEntry,
    250,
    scrollable: find.byType(Scrollable).first,
  );
  await _tapVisible(tester, progressEntry);
  final restoredGoal = find.text('Mastered 0/7 words');
  await tester.scrollUntilVisible(
    restoredGoal,
    250,
    scrollable: find.byType(Scrollable).first,
  );
  expect(restoredGoal, findsOneWidget);
}

Future<void> _faultGate(
  WidgetTester tester,
  PracticeProcessSandbox sandbox,
) async {
  var info = await developer.Service.getInfo();
  if (info.serverWebSocketUri == null) {
    info = await developer.Service.controlWebServer(
      enable: true,
      silenceOutput: true,
    );
  }
  final service = info.serverWebSocketUri;
  if (service == null) throw StateError('Debug VM service is unavailable');
  final row = _read(sandbox.databasePath);
  _writeMarker(sandbox, 'fault-ready', {
    ...row,
    'vm_service': service.toString(),
  });
  await _until(
    tester,
    () => File(p.join(sandbox.root.path, 'fault-go')).existsSync(),
  );
}

Future<void> _verifyFault(
  WidgetTester tester,
  PracticeProcessSandbox sandbox,
  AppState state,
) async {
  final before =
      jsonDecode(
            File(
              p.join(sandbox.root.path, 'fault-ready.json'),
            ).readAsStringSync(),
          )
          as Map;
  final point = practiceProcessSetting('PRACTICE_PROCESS_TEST_BREAK');
  final expected = point == 'transaction' || point == 'before' ? 0 : 1;
  final row = _read(sandbox.databasePath);
  expect(row['cursor'], expected);
  expect(row['receipts'], expected);
  expect(row['events'], expected);
  expect(
    row['outbox'],
    0,
    reason: 'Startup must consume committed task intents',
  );
  expect(row['tasks'], expected);
  expect(state.practiceTodaySessions, expected);
  expect(state.practiceTodayReviewed, expected);
  expect(state.practiceSessionHistory, isEmpty);

  await _until(
    tester,
    () => find
        .byKey(const ValueKey('practice-recovery-entry'))
        .evaluate()
        .isNotEmpty,
  );
  await _tapVisible(
    tester,
    find.byKey(const ValueKey('practice-recovery-entry')),
  );
  final resume = find.byKey(
    ValueKey('practice-recovery-resume-${before['session_id']}'),
  );
  await _until(tester, () => resume.evaluate().isNotEmpty);
  await _tapVisible(tester, resume);
  await _until(
    tester,
    () => find.byType(PracticeSessionPage).evaluate().isNotEmpty,
  );
  final page = tester.widget<PracticeSessionPage>(
    find.byType(PracticeSessionPage),
  );
  expect(page.recoveredSession!.cursor, expected);
  expect(page.words.map((word) => word.word), ['alpha', 'beta']);
  if (expected == 0) {
    expect(find.text('alpha'), findsWidgets);
    await _tapPracticeAnswer(tester, 'Not yet');
    await _until(tester, () => find.text('beta').evaluate().isNotEmpty);
  } else {
    expect(find.text('beta'), findsWidgets);
  }
  await _tapPracticeAnswer(tester, 'Remembered');
  await _until(
    tester,
    () => find
        .byKey(const ValueKey('practice-session-result'))
        .evaluate()
        .isNotEmpty,
  );
  final complete = _read(sandbox.databasePath);
  expect(complete['cursor'], 2);
  expect(complete['receipts'], 2);
  expect(complete['events'], 2);
  expect(complete['tasks'], 1);
  expect(complete['outbox'], 0);
  expect(state.practiceTodaySessions, 1);
  expect(state.practiceTodayReviewed, 2);
  expect(state.practiceSessionHistory, hasLength(1));
  _writeMarker(sandbox, 'fault-verify', complete);
  if (Platform.isAndroid) {
    await _until(
      tester,
      () => File(p.join(sandbox.root.path, 'evidence-collected')).existsSync(),
    );
  }
}

int _cursor(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    final exists = db.select(
      "SELECT 1 FROM sqlite_master WHERE name='practice_sessions'",
    );
    if (exists.isEmpty) return -1;
    final rows = db.select('SELECT cursor FROM practice_sessions');
    return rows.isEmpty ? -1 : rows.single['cursor'] as int;
  } finally {
    db.dispose();
  }
}

Map<String, Object?> _read(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    final session = db
        .select('SELECT session_id,cursor,total FROM practice_sessions')
        .single;
    int count(String table) =>
        db.select('SELECT COUNT(*) AS n FROM $table').single['n'] as int;
    final tasks =
        db
                .select(
                  "SELECT COUNT(*) AS n FROM words WHERE wordbook_id=(SELECT id FROM wordbooks WHERE path='builtin:task')",
                )
                .single['n']
            as int;
    return {
      'session_id': session['session_id'],
      'cursor': session['cursor'],
      'total': session['total'],
      'receipts': count('practice_answer_receipts'),
      'events': count('word_memory_events'),
      'outbox': count('practice_task_outbox'),
      'tasks': tasks,
      'pid': pid,
      'executable': Platform.resolvedExecutable,
      'journal_mode': db.select('PRAGMA journal_mode').single.values.single,
    };
  } finally {
    db.dispose();
  }
}

void _writeMarker(
  PracticeProcessSandbox sandbox,
  String name,
  Map<String, Object?> row,
) {
  final path = p.join(sandbox.root.path, '$name.json');
  File('$path.tmp').writeAsStringSync(jsonEncode(row), flush: true);
  File('$path.tmp').renameSync(path);
}

Future<void> _markAndWait(
  PracticeProcessSandbox sandbox,
  String phase,
  Map<String, Object?> row,
) async {
  _writeMarker(sandbox, phase, row);
  // The parent verifies this process and terminates it, without closing AppState.
  await Completer<void>().future;
}

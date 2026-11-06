import 'dart:io';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' as riverpod;
import 'package:provider/provider.dart' show ChangeNotifierProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/study_practice_entry.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/theme/app_theme.dart';
import 'test_support/app_state_test_doubles.dart';

Future<void> waitForTodayPlan(
  WidgetTester tester,
  bool Function() ready,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  do {
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
    if (ready()) return;
  } while (DateTime.now().isBefore(deadline));
  fail('Today plan did not reach the expected UI state');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory temp;
  late AppDatabaseService database;
  late AppState state;
  late Database sql;
  late List<WordEntry> words;
  PracticeSessionSubmission answer(int index) => PracticeSessionSubmission(
    question: PracticeQuestionIdentity(sessionId: 'durable', index: index),
    entry: words.first,
    remembered: true,
    createdAt: DateTime.now(),
  );
  Future<void> commit(PracticeSessionSubmission input) =>
      state.commitPracticeSessionAnswer(
        submission: input,
        title: 'Durable',
        words: words,
      );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('appstate-durable-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => temp.path);
    AppLogService.instance.resetForTest();
    database = AppDatabaseService(WordbookImportService());
    await database.init();
    await database.importWordbook(
      sourcePath: 'custom:durable',
      name: 'durable',
      entries: const [
        WordEntryPayload(word: 'alpha', fields: []),
        WordEntryPayload(word: 'beta', fields: []),
      ],
    );
    final book = database.getWordbooks().firstWhere(
      (book) => book.path == 'custom:durable',
    );
    words = database.getWords(book.id);
    words = [words.first, words.first];
    final settings = SettingsService(database);
    state = AppState(
      database: database,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
    );
    sql = sqlite3.open(database.dbPath);
  });
  tearDown(() async {
    await state.closePracticePersistence();
    state.dispose();
    sql.dispose();
    database.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await temp.delete(recursive: true);
  });

  Future<void> closeHub(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    var closed = false;
    Object? closeError;
    await tester.runAsync(() async {
      state.closePracticePersistence().then(
        (_) {
          closed = true;
        },
        onError: (Object error) {
          closeError = error;
          closed = true;
        },
      );
    });
    await waitForTodayPlan(tester, () => closed);
    expect(closeError, isNull);
  }

  test('unchanged task projection keeps answer notification local', () async {
    await state.init();
    var global = 0, practice = 0;
    void onGlobal() => global++;
    void onPractice() => practice++;
    state.addListener(onGlobal);
    state.practiceRevisionListenable.addListener(onPractice);
    try {
      await commit(answer(0));
      expect(state.practiceTotalReviewed, 1);
      expect(practice, greaterThan(0));
      expect(global, 0);
    } finally {
      state.removeListener(onGlobal);
      state.practiceRevisionListenable.removeListener(onPractice);
    }
  });

  test('task membership and metadata changes still notify globally', () async {
    await state.init();
    var global = 0;
    void onGlobal() => global++;
    state.addListener(onGlobal);
    try {
      await commit(
        PracticeSessionSubmission(
          question: const PracticeQuestionIdentity(
            sessionId: 'durable',
            index: 0,
          ),
          entry: words.first,
          remembered: false,
          addToTask: true,
          createdAt: DateTime.now(),
        ),
      );
      expect(state.isTaskEntry(words.first), isTrue);
      expect(global, greaterThan(0));
      final task = state.wordbooks.firstWhere((b) => b.path == 'builtin:task');
      expect(task.wordCount, 1);
      sql.execute('UPDATE wordbooks SET name=? WHERE id=?', [
        'changed metadata',
        task.id,
      ]);
      global = 0;
      await commit(answer(1));
      expect(global, greaterThan(0));
      expect(
        state.wordbooks.firstWhere((b) => b.id == task.id).name,
        'changed metadata',
      );
    } finally {
      state.removeListener(onGlobal);
    }
  });

  test(
    'today quota survives duplicate positions and database reopen',
    () async {
      await state.init();
      final book = database.getWordbooks().firstWhere(
        (b) => b.path == 'custom:durable',
      );
      await state.selectWordbook(book);
      state.saveLearningGoal(
        LearningGoal(
          targetWordCount: 10,
          createdAt: DateTime.now(),
          deadline: DateTime.now().add(const Duration(days: 10)),
          dailyNewQuota: 1,
        ),
      );
      expect(state.learningTodayPlan()!.fresh.length, 1);
      await commit(answer(0));
      await commit(answer(1));
      expect(database.learningTodayAnswerCounts(book.id, DateTime.now()), {
        words.first.id!: 2,
      });
      expect(state.learningTodayPlan()!.newCompleted, 1);
      expect(state.learningTodayPlan()!.fresh, isEmpty);
      await state.closePracticePersistence();
      state.dispose();
      database.dispose();
      database = AppDatabaseService(WordbookImportService());
      await database.init();
      final settings = SettingsService(database);
      state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
      );
      await state.init();
      await state.selectWordbook(book);
      expect(state.learningTodayPlan()!.newCompleted, 1);
      expect(state.learningTodayPlan()!.fresh, isEmpty);
      final tomorrow = DateTime.now().add(const Duration(days: 1));
      expect(state.learningTodayPlan(now: tomorrow)!.fresh.length, 1);
    },
  );

  test('failed transaction does not consume a today quota', () async {
    await state.init();
    final book = database.getWordbooks().firstWhere(
      (b) => b.path == 'custom:durable',
    );
    await state.selectWordbook(book);
    final before = state.learningTodayPlan()!;
    sql.execute(
      "CREATE TRIGGER fail_today BEFORE INSERT ON word_memory_events BEGIN SELECT RAISE(ABORT,'injected'); END",
    );
    await expectLater(commit(answer(0)), throwsA(isA<Exception>()));
    expect(
      state.learningTodayPlan()!.queue.map((e) => e.id),
      before.queue.map((e) => e.id),
    );
    expect(
      database.learningTodayAnswerCounts(book.id, DateTime.now()),
      isEmpty,
    );
  });

  testWidgets(
    'actual hub launches the displayed today queue and saves it before first answer',
    (tester) async {
      await tester.runAsync(() async {
        await state.init().timeout(const Duration(seconds: 10));
        final book = database.getWordbooks().firstWhere(
          (b) => b.path == 'custom:durable',
        );
        await state.selectWordbook(book).timeout(const Duration(seconds: 10));
      });
      state.setUiLanguage('en');
      final preview = state.learningTodayPlan()!;
      await tester.pumpWidget(
        riverpod.ProviderScope(
          overrides: [appStateProvider.overrideWith((_) => state)],
          child: ChangeNotifierProvider<AppState>.value(
            value: state,
            child: MaterialApp(
              theme: buildAppTheme(state.config.appearance),
              home: const Scaffold(body: PracticePage()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('practice-today-start'));
      await tester.ensureVisible(button);
      await waitForTodayPlan(
        tester,
        () => tester.widget<FilledButton>(button).onPressed != null,
      );
      final launch = tester.widget<FilledButton>(button).onPressed!;
      await tester.runAsync(() async {
        launch();
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await state.waitForPracticeSubmission().timeout(
          const Duration(seconds: 10),
        );
      });
      await waitForTodayPlan(
        tester,
        () =>
            find.byType(PracticeSessionPage).evaluate().isNotEmpty &&
            find.text('Remembered').evaluate().isNotEmpty,
      );
      final session = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(session.words.map((e) => e.id), preview.queue.map((e) => e.id));
      expect(session.shuffle, false);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await state.waitForPracticeSubmission().timeout(
          const Duration(seconds: 10),
        );
      });
      expect(
        sql.select('SELECT * FROM practice_session_recovery'),
        hasLength(1),
      );
      expect(sql.select('SELECT * FROM word_memory_events'), isEmpty);
      await closeHub(tester);
      expect(tester.takeException(), isNull);
    },
  );

  Future<void> mountHub(WidgetTester tester, Widget page) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(
        riverpod.ProviderScope(
          overrides: [appStateProvider.overrideWith((_) => state)],
          child: ChangeNotifierProvider<AppState>.value(
            value: state,
            child: MaterialApp(
              theme: buildAppTheme(state.config.appearance),
              home: Scaffold(body: page),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await state.waitForPracticeSubmission();
    });
    await tester.pumpAndSettle();
  }

  testWidgets(
    'actual hub goal changes and book switches update the displayed queue',
    (tester) async {
      await tester.runAsync(() async {
        await database.importWordbook(
          sourcePath: 'custom:other',
          name: 'Other',
          entries: const [WordEntryPayload(word: 'other', fields: [])],
        );
        await state.init();
        await state.selectWordbook(
          database.getWordbooks().firstWhere((b) => b.path == 'custom:durable'),
        );
      });
      state.setUiLanguage('en');
      final bookA = state.selectedWordbook!;
      LearningGoal target(int quota) => LearningGoal(
        targetWordCount: 20,
        createdAt: DateTime.now(),
        deadline: DateTime.now().add(const Duration(days: 20)),
        dailyNewQuota: quota,
        scopeWordbookId: bookA.id,
      );
      state.saveLearningGoal(target(1));
      await mountHub(tester, const PracticePage());
      await waitForTodayPlan(
        tester,
        () => find.text('Review 0 · New 1 · Deferred 0').evaluate().isNotEmpty,
      );
      expect(find.text('Review 0 · New 1 · Deferred 0'), findsOneWidget);
      state.saveLearningGoal(target(2));
      await tester.pump(const Duration(milliseconds: 20));
      await waitForTodayPlan(
        tester,
        () => find.text('Review 0 · New 2 · Deferred 0').evaluate().isNotEmpty,
      );
      expect(find.text('Review 0 · New 2 · Deferred 0'), findsOneWidget);
      await tester.runAsync(
        () => state.selectWordbook(
          database.getWordbooks().firstWhere((b) => b.path == 'custom:other'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 20));
      expect(state.learningTodayPlan()!.goalScopeMismatch, true);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('practice-today-start')),
            )
            .onPressed,
        isNull,
      );
      state.clearLearningGoal();
      await tester.pump(const Duration(milliseconds: 20));
      await waitForTodayPlan(
        tester,
        () => find.text('Review 0 · New 1 · Deferred 0').evaluate().isNotEmpty,
      );
      expect(find.text('Review 0 · New 1 · Deferred 0'), findsOneWidget);
      expect(state.learningTodayPlan()!.queue.single.word, 'other');
      await closeHub(tester);
    },
  );

  testWidgets(
    'actual study continuation preserves original queue after a new book and goal',
    (tester) async {
      late List<WordEntry> original;
      await tester.runAsync(() async {
        await database.importWordbook(
          sourcePath: 'custom:other',
          name: 'Other',
          entries: const [WordEntryPayload(word: 'other', fields: [])],
        );
        await state.init();
        final book = database.getWordbooks().firstWhere(
          (b) => b.path == 'custom:durable',
        );
        await state.selectWordbook(book);
        original = database.getWords(book.id).reversed.toList();
        final context = PracticeRecoveryContext(
          sessionId: 'study-original',
          title: 'Original',
          words: original,
        );
        await state.preparePracticeRecovery(
          context,
          PracticeSessionPreferences.defaults.toJsonMap(),
        );
        await state.commitPracticeSessionAnswer(
          submission: PracticeSessionSubmission(
            question: const PracticeQuestionIdentity(
              sessionId: 'study-original',
              index: 0,
            ),
            entry: original.first,
            remembered: true,
            recoveryView: PracticeSessionPreferences.defaults.toJsonMap(),
            createdAt: DateTime.now(),
          ),
          title: 'Original',
          words: original,
          recoveryContext: context,
        );
        await state.selectWordbook(
          database.getWordbooks().firstWhere((b) => b.path == 'custom:other'),
        );
      });
      state.setUiLanguage('en');
      state.saveLearningGoal(
        LearningGoal(
          targetWordCount: 10,
          createdAt: DateTime.now(),
          deadline: DateTime.now().add(const Duration(days: 10)),
          dailyNewQuota: 1,
        ),
      );
      await mountHub(
        tester,
        StudyPracticeEntry(
          onOpenPractice: () => fail('Expected recovery, not a new plan'),
        ),
      );
      final open = tester
          .widget<IconButton>(
            find.byKey(const ValueKey('study-practice-continue')),
          )
          .onPressed!;
      await tester.runAsync(() async {
        open();
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await state.waitForPracticeSubmission();
      });
      await tester.pumpAndSettle();
      final resume = tester
          .widget<FilledButton>(
            find.byKey(
              const ValueKey('practice-recovery-resume-study-original'),
            ),
          )
          .onPressed!;
      await tester.runAsync(() async {
        resume();
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await state.waitForPracticeSubmission();
      });
      await tester.pumpAndSettle();
      final session = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(session.recoveredSession!.cursor, 1);
      expect(
        session.recoveredSession!.recoveryContext.sessionId,
        'study-original',
      );
      expect(session.words.map((e) => e.id), original.map((e) => e.id));
      expect(sql.select('SELECT * FROM practice_sessions'), hasLength(1));
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(1));
      expect(state.selectedWordbook!.path, 'custom:other');
      await closeHub(tester);
      expect(tester.takeException(), isNull);
    },
  );

  PracticeSessionSubmission taskAnswer() => PracticeSessionSubmission(
    question: const PracticeQuestionIdentity(sessionId: 'durable', index: 0),
    entry: words.first,
    remembered: false,
    addToTask: true,
    createdAt: DateTime.now(),
  );

  test(
    'actual AppState reads full recovery after reconstruction without recounting',
    () async {
      final context = PracticeRecoveryContext(
        sessionId: 'durable',
        title: 'Durable',
        words: words,
      );
      await state.preparePracticeRecovery(
        context,
        PracticeSessionPreferences.defaults.toJsonMap(),
      );
      expect(state.practiceTodaySessions, 0);
      expect(
        (await state.listPracticeRecovery()).single['recoverability'],
        'complete',
      );
      await commit(answer(0));
      await state.closePracticePersistence();
      state.dispose();
      database = AppDatabaseService(WordbookImportService());
      await database.init();
      final settings = SettingsService(database);
      state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
      );
      final restored = await state.readPracticeRecovery('durable');
      expect(restored.cursor, 1);
      expect(restored.answers.single.quality, 4);
      expect(state.practiceTodayReviewed, 1);
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(1));
      await state.setPracticeRecoveryStatus('durable', 'abandoned');
      expect((await state.readPracticeRecovery('durable')).status, 'abandoned');
    },
  );

  test(
    'failed worker lease cleanup recovers in the same app before a fresh backup',
    () async {
      await state.preparePracticeRecovery(
        PracticeRecoveryContext(
          sessionId: 'durable',
          title: 'Durable',
          words: words,
        ),
        PracticeSessionPreferences.defaults.toJsonMap(),
      );
      sql.execute(
        "CREATE TRIGGER fail_lease_cleanup BEFORE DELETE ON practice_writer_lease BEGIN SELECT RAISE(ABORT,'cleanup failure'); END",
      );
      await expectLater(commit(answer(0)), throwsA(isA<Exception>()));
      expect(state.practiceTodayReviewed, 1);
      await expectLater(
        state.closePracticePersistence(),
        throwsA(isA<Exception>()),
      );
      expect(sql.select('SELECT * FROM practice_writer_lease'), hasLength(1));
      sql.execute('DROP TRIGGER fail_lease_cleanup');
      final restored = await state.readPracticeRecovery('durable');
      expect(restored.cursor, 1);
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(1));
      expect(database.hasActivePracticeWriter, false);
    },
  );

  test(
    'committed task is visible and manual removal survives exact answer replay',
    () async {
      await state.init();
      final input = taskAnswer();
      final taskBook = database.getWordbooks().firstWhere(
        (b) => b.path == 'builtin:task',
      );
      await state.selectWordbook(taskBook);
      await commit(input);
      expect(state.isTaskEntry(words.first), true);
      expect(state.selectedWordbook!.wordCount, 1);
      expect(state.words, hasLength(1));
      expect(database.getWords(taskBook.id), hasLength(1));
      await state.toggleTaskWord(words.first);
      expect(state.isTaskEntry(words.first), false);
      await commit(input);
      expect(state.isTaskEntry(words.first), false);
      expect(database.getWords(taskBook.id), isEmpty);
      expect(sql.select('SELECT * FROM practice_task_outbox'), isEmpty);
    },
  );

  test(
    'startup consumes retained task after a successful answer with failed side effect',
    () async {
      sql.execute(
        "CREATE TRIGGER fail_tasks BEFORE INSERT ON words WHEN NEW.wordbook_id=(SELECT id FROM wordbooks WHERE path='builtin:task') BEGIN SELECT RAISE(ABORT,'task failure'); END",
      );
      await commit(taskAnswer());
      expect(state.practiceTodayReviewed, 1);
      expect(state.isTaskEntry(words.first), false);
      expect(sql.select('SELECT * FROM practice_task_outbox'), hasLength(1));
      await state.closePracticePersistence();
      state.dispose();
      sql.execute('DROP TRIGGER fail_tasks');
      database = AppDatabaseService(WordbookImportService());
      await database.init();
      final settings = SettingsService(database);
      state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
      );
      await state.init();
      expect(state.isTaskEntry(words.first), true);
      expect(sql.select('SELECT * FROM practice_task_outbox'), isEmpty);
      expect(state.practiceTodayReviewed, 1);
    },
  );

  test(
    'manual clear drains earlier intents before removing membership',
    () async {
      await state.init();
      sql.execute(
        "CREATE TRIGGER fail_tasks BEFORE INSERT ON words WHEN NEW.wordbook_id=(SELECT id FROM wordbooks WHERE path='builtin:task') BEGIN SELECT RAISE(ABORT,'task failure'); END",
      );
      final input = taskAnswer();
      await commit(input);
      expect(sql.select('SELECT * FROM practice_task_outbox'), hasLength(1));
      sql.execute('DROP TRIGGER fail_tasks');
      await state.clearTaskWordbook();
      await commit(input);
      expect(state.isTaskEntry(words.first), false);
      expect(sql.select('SELECT * FROM practice_task_outbox'), isEmpty);
    },
  );

  test(
    'manual task change waits for accepted answer and failed drain prevents deletion',
    () async {
      await state.init();
      final input = taskAnswer();
      final saved = commit(input);
      final removed = state.toggleTaskWord(words.first);
      await Future.wait([saved, removed]);
      expect(state.isTaskEntry(words.first), false);
      expect(sql.select('SELECT * FROM practice_task_outbox'), isEmpty);
      final second = PracticeSessionSubmission(
        question: const PracticeQuestionIdentity(
          sessionId: 'durable',
          index: 1,
        ),
        entry: words.first,
        remembered: false,
        addToTask: true,
        createdAt: DateTime.now(),
      );
      sql.execute(
        "CREATE TRIGGER fail_tasks BEFORE INSERT ON words WHEN NEW.wordbook_id=(SELECT id FROM wordbooks WHERE path='builtin:task') BEGIN SELECT RAISE(ABORT,'task failure'); END",
      );
      await commit(second);
      await state.toggleTaskWord(words.first);
      expect(sql.select('SELECT * FROM practice_task_outbox'), hasLength(1));
      expect(state.practiceTodayReviewed, 2);
    },
  );

  test(
    'actual AppState publishes only committed counters and memory progress',
    () async {
      final input = answer(0);
      final future = commit(input);
      expect(state.practiceTodayReviewed, 0);
      expect(state.memoryProgressForWordEntry(words.first), isNull);
      await future;
      expect(state.practiceTodayReviewed, 1);
      expect(state.practiceTodaySessions, 1);
      expect(state.memoryProgressForWordEntry(words.first)!.timesPlayed, 1);
      expect(database.hasActivePracticeWriter, false);
      await commit(input);
      expect(state.practiceTodayReviewed, 1);
      await commit(answer(1));
      expect(state.practiceTodayReviewed, 2);
      expect(state.practiceSessionHistory.single.total, 2);
    },
  );

  test(
    'actual failure leaves UI unchanged and original retry commits once',
    () async {
      sql.execute(
        "CREATE TRIGGER fail_durable BEFORE INSERT ON word_memory_events BEGIN SELECT RAISE(ABORT,'injected'); END",
      );
      final input = answer(0);
      await expectLater(commit(input), throwsA(isA<Exception>()));
      expect(state.practiceTodayReviewed, 0);
      expect(state.practiceTodaySessions, 0);
      expect(sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
      expect(database.hasActivePracticeWriter, false);
      sql.execute('DROP TRIGGER fail_durable');
      await commit(input);
      await commit(input);
      expect(state.practiceTodayReviewed, 1);
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(1));
    },
  );

  test(
    'settings wait for submission and cannot overwrite committed counters',
    () async {
      final saved = commit(answer(0));
      state.updatePracticeSessionPreferences(showHintsByDefault: true);
      state.updatePracticeRoundSettings(roundSize: 13);
      expect(state.practiceShowHintsByDefault, false);
      expect(
        () => state.recordPracticeAnswer(entry: words.first, remembered: true),
        throwsStateError,
      );
      await saved;
      expect(state.practiceShowHintsByDefault, true);
      final settings = SettingsService(database);
      expect(
        settings.loadPracticeDashboard().sessionPrefs.showHintsByDefault,
        true,
      );
      expect(settings.loadPracticeDashboard().totalReviewed, 1);
      expect(settings.loadPracticeDashboard().roundSettings.roundSize, 13);
      await commit(answer(1));
      expect(settings.loadPracticeDashboard().totalReviewed, 2);
      expect(
        settings.loadPracticeDashboard().sessionPrefs.showHintsByDefault,
        true,
      );
    },
  );

  test(
    'close waits for accepted answer and a new writer can resume ownership',
    () async {
      final input = answer(0);
      final saved = commit(input);
      final closed = state.closePracticePersistence();
      await saved;
      await closed;
      expect(database.hasActivePracticeWriter, false);
      await commit(input);
      expect(state.practiceTodayReviewed, 1);
    },
  );

  test(
    'AppState disposal drains accepted submission before closing primary DB',
    () async {
      final saved = commit(answer(0));
      state.dispose();
      await saved;
      await state.closePracticePersistence();
      expect(
        sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(1));
    },
  );
  testWidgets(
    'leaving the real page during save still commits its task intent',
    (tester) async {
      final showPage = ValueNotifier(true);
      addTearDown(showPage.dispose);
      state.setUiLanguage('en');
      state.updatePracticeSessionPreferences(
        showAnswerFeedbackDialog: false,
        autoAddWeakWordsToTask: true,
      );
      await tester.runAsync(() async {
        await tester.pumpWidget(
          riverpod.ProviderScope(
            overrides: [appStateProvider.overrideWith((_) => state)],
            child: ChangeNotifierProvider<AppState>.value(
              value: state,
              child: MaterialApp(
                theme: buildAppTheme(state.config.appearance),
                home: ValueListenableBuilder<bool>(
                  valueListenable: showPage,
                  builder: (_, visible, _) => visible
                      ? PracticeSessionPage(
                          title: 'Leave during save',
                          words: words,
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        await state.waitForPracticeSubmission();
      });
      await tester.pumpAndSettle();
      expect(
        sql.select('SELECT * FROM practice_session_recovery'),
        hasLength(1),
      );
      expect(
        sql.select('SELECT cursor FROM practice_sessions').single['cursor'],
        0,
      );
      expect(state.practiceTodaySessions, 0);
      await tester.tap(
        find.byKey(const ValueKey<String>('practice-session-settings-toggle')),
      );
      await tester.pumpAndSettle();
      final hintSwitch = find.byKey(
        const ValueKey<String>('practice-hint-default-switch'),
      );
      await tester.scrollUntilVisible(
        hintSwitch,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      final changeHint = tester.widget<SwitchListTile>(hintSwitch).onChanged!;
      await tester.runAsync(() async {
        changeHint(true);
        await Future<void>.delayed(Duration.zero);
        await state.waitForPracticeSubmission();
      });
      final storedView =
          jsonDecode(
                sql
                        .select(
                          'SELECT view_json FROM practice_session_recovery',
                        )
                        .single['view_json']
                    as String,
              )
              as Map;
      expect(storedView['showHintsByDefault'], true);
      final missed = find.widgetWithText(OutlinedButton, 'Not yet');
      await tester.scrollUntilVisible(
        missed,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      final submit = tester.widget<OutlinedButton>(missed).onPressed!;
      await tester.runAsync(() async {
        submit();
        showPage.value = false;
        await tester.pump();
        await state.waitForPracticeSubmission();
      });
      expect(state.practiceTodayReviewed, 1);
      expect(state.isTaskEntry(words.first), true);
      final taskBook = database.getWordbooks().firstWhere(
        (b) => b.path == 'builtin:task',
      );
      expect(database.getWords(taskBook.id), hasLength(1));
      expect(sql.select('SELECT * FROM practice_task_outbox'), isEmpty);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() => state.closePracticePersistence());
    },
  );

  testWidgets(
    'real page commits through SQLite and retries a rolled back answer',
    (tester) async {
      state.setUiLanguage('en');
      state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: false);
      sql.execute(
        "CREATE TRIGGER fail_page BEFORE INSERT ON word_memory_events BEGIN SELECT RAISE(ABORT,'injected'); END",
      );
      await tester.runAsync(() async {
        await tester.pumpWidget(
          riverpod.ProviderScope(
            overrides: [appStateProvider.overrideWith((_) => state)],
            child: ChangeNotifierProvider<AppState>.value(
              value: state,
              child: MaterialApp(
                theme: buildAppTheme(state.config.appearance),
                home: PracticeSessionPage(title: 'Actual save', words: words),
              ),
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        await state.waitForPracticeSubmission();
      });
      await tester.pumpAndSettle();
      final remember = find.widgetWithText(FilledButton, 'Remembered');
      await tester.scrollUntilVisible(
        remember,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      final submit = tester.widget<FilledButton>(remember).onPressed!;
      await tester.runAsync(() async {
        submit();
        await state.waitForPracticeSubmission();
      });
      await tester.pumpAndSettle();
      expect(state.practiceTodayReviewed, 0);
      expect(find.text('Save could not be confirmed'), findsOneWidget);
      expect(sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
      sql.execute('DROP TRIGGER fail_page');
      final retry = tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Retry save'))
          .onPressed!;
      await tester.runAsync(() async {
        retry();
        await state.waitForPracticeSubmission();
      });
      await tester.pumpAndSettle();
      expect(state.practiceTodayReviewed, 1);
      expect(state.practiceTodaySessions, 1);
      expect(find.text('Save could not be confirmed'), findsNothing);
      expect(
        sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(1));
      expect(tester.takeException(), isNull);
      await tester.runAsync(() => state.closePracticePersistence());
    },
  );
  test(
    'concurrent accepted positions serialize without duplicate session counts',
    () async {
      final first = commit(answer(0));
      final second = commit(answer(1));
      await Future.wait([first, second]);
      expect(state.practiceTodayReviewed, 2);
      expect(state.practiceTodaySessions, 1);
      expect(state.practiceSessionHistory, hasLength(1));
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(2));
    },
  );

  test('reused identity cannot change its registered title or queue', () async {
    await commit(answer(0));
    await expectLater(
      state.commitPracticeSessionAnswer(
        submission: answer(1),
        title: 'Changed',
        words: words,
      ),
      throwsStateError,
    );
    expect(state.practiceTodayReviewed, 1);
    expect(sql.select('SELECT * FROM practice_answer_receipts'), hasLength(1));
    await commit(answer(1));
    expect(state.practiceTodayReviewed, 2);
  });
  test(
    'handover drains legacy answers before opening the async writer',
    () async {
      final other = database.getWords(words.first.wordbookId).last;
      state.recordPracticeAnswer(entry: other, remembered: false);
      expect(sql.select('SELECT * FROM word_memory_events'), isEmpty);
      await commit(answer(0));
      expect(state.practiceTodayReviewed, 2);
      expect(state.practiceTodaySessions, 1);
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(2));
      expect(state.memoryProgressForWordEntry(other)!.timesPlayed, 1);
      expect(state.memoryProgressForWordEntry(words.first)!.timesPlayed, 1);
    },
  );
}

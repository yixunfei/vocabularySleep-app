import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_learning_goal_card.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_page.dart';

import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  late List<WordEntry> queue;
  late PracticeRecoveryContext definition;
  late DateTime today;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PracticeRecoveryHarness();
    await h.setUp();
    await h.state.init();
    await h.state.selectWordbook(
      h.state.wordbooks.firstWhere((b) => b.id == h.words.first.wordbookId),
    );
    final now = DateTime.now();
    today = DateTime(now.year, now.month, now.day);
    h.state.saveLearningGoal(
      LearningGoal(
        targetWordCount: 10,
        deadline: today.add(const Duration(days: 30)),
        createdAt: today,
      ),
    );
    queue = [h.words.first, h.words.last, h.words.first];
    definition = PracticeRecoveryContext(
      sessionId: 'activity',
      title: 'Activity round',
      words: queue,
      shuffled: false,
    );
  });
  tearDown(() => h.tearDown());

  Future<void> prepare() => h.state.preparePracticeRecovery(
    definition,
    PracticeRecoveryHarness.preferences.toJsonMap(),
  );

  PracticeSessionSubmission answer(int index, {DateTime? at}) =>
      PracticeSessionSubmission(
        question: PracticeQuestionIdentity(sessionId: 'activity', index: index),
        entry: queue[index],
        remembered: true,
        createdAt: at ?? today.add(const Duration(hours: 12)),
        recoveryView: PracticeRecoveryHarness.preferences.toJsonMap(),
      );

  Future<void> commit(PracticeSessionSubmission input) =>
      h.state.commitPracticeSessionAnswer(
        submission: input,
        title: definition.title,
        words: queue,
        recoveryContext: definition,
      );

  void expectActivity({required int reviewed, required int streak}) {
    for (final report in [
      h.state.learningProgressReport,
      h.state.learningGoalProgressReport!,
    ]) {
      expect(report.reviewedToday, reviewed);
      expect(report.currentStreakDays, streak);
    }
  }

  Future<void> insertDay(DateTime at, int reviewed) async {
    final day =
        '${at.year}-'
        '${at.month.toString().padLeft(2, '0')}-'
        '${at.day.toString().padLeft(2, '0')}';
    h.sql.execute(
      'INSERT INTO practice_daily_totals VALUES(?,?,0,0) '
      'ON CONFLICT(date_key) DO UPDATE SET reviewed=excluded.reviewed',
      [day, reviewed],
    );
  }

  testWidgets('unfinished committed practice updates the visible goal habit', (
    tester,
  ) async {
    await h.mount(
      tester,
      const Scaffold(body: PracticePage(section: PracticeHubSection.progress)),
    );
    await h.drive(tester, () async {
      await tester.scrollUntilVisible(
        find.byType(PracticeLearningGoalCard),
        250,
        scrollable: find.byType(Scrollable).first,
      );
    });
    var globalNotifications = 0;
    void onGlobal() => globalNotifications++;
    h.state.addListener(onGlobal);
    try {
      await h.drive(tester, () => commit(answer(0)));
      expect(h.state.practiceSessionHistory, isEmpty);
      expect(h.state.practiceTodayReviewed, 1);
      expect(
        tester
            .widget<PracticeLearningGoalCard>(
              find.byType(PracticeLearningGoalCard),
            )
            .report!
            .currentStreakDays,
        1,
      );
      expectActivity(reviewed: 1, streak: 1);
      expect(globalNotifications, 0);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
    } finally {
      h.state.removeListener(onGlobal);
      await h.disposeUi(tester);
    }
  });

  test('cross-day round counts answers on each committed day', () async {
    final yesterday = DateTime(today.year, today.month, today.day - 1, 12);
    await commit(answer(0, at: yesterday));
    expect(h.state.practiceSessionHistory, isEmpty);
    expectActivity(reviewed: 0, streak: 1);
    await commit(answer(1));
    expectActivity(reviewed: 1, streak: 2);
    await commit(answer(2));
    expect(h.state.practiceSessionHistory.single.total, 3);
    expectActivity(reviewed: 2, streak: 2);
    expect(h.state.practiceTodayReviewed, 2);
  });

  test(
    'abandoned partial practice keeps its study day after reopening',
    () async {
      await commit(answer(0));
      await h.state.setPracticeRecoveryStatus('activity', 'abandoned');
      expect(h.state.practiceSessionHistory, isEmpty);
      expectActivity(reviewed: 1, streak: 1);
      final oldDatabase = h.database;
      await h.rebuildState();
      oldDatabase.dispose();
      await h.state.init();
      await h.state.selectWordbook(
        h.state.wordbooks.firstWhere((b) => b.id == h.words.first.wordbookId),
      );
      expectActivity(reviewed: 1, streak: 1);
      expect(
        h.sql
            .select('SELECT status FROM practice_session_recovery')
            .single['status'],
        'abandoned',
      );
    },
  );

  test('rollback stays absent and frozen retry or replay count once', () async {
    await prepare();
    final input = answer(0);
    h.sql.execute(
      'CREATE TRIGGER fail_activity BEFORE INSERT ON word_memory_events '
      "BEGIN SELECT RAISE(ABORT,'injected activity failure'); END",
    );
    await expectLater(commit(input), throwsA(isA<Exception>()));
    expectActivity(reviewed: 0, streak: 0);
    expect(h.sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
    h.sql.execute('DROP TRIGGER fail_activity');
    await commit(input);
    expectActivity(reviewed: 1, streak: 1);
    await commit(input);
    expectActivity(reviewed: 1, streak: 1);
    expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(1));
  });

  test(
    'temporary words count as practice without inventing word events',
    () async {
      queue = [
        const WordEntry(wordbookId: 0, word: 'temporary', fields: []),
        h.words.first,
      ];
      definition = PracticeRecoveryContext(
        sessionId: 'activity',
        title: 'Activity round',
        words: queue,
        shuffled: false,
      );
      await commit(answer(0));
      expect(h.sql.select('SELECT * FROM word_memory_events'), isEmpty);
      expectActivity(reviewed: 1, streak: 1);
      expect(h.state.learningGoalProgressReport!.laneDistribution.newCount, 2);
    },
  );

  test(
    'global habit remains global while goal word counters stay scoped',
    () async {
      await h.database.importWordbook(
        sourcePath: 'custom:activity-other',
        name: 'Activity other',
        entries: const [WordEntryPayload(word: 'other', fields: [])],
      );
      final other = h.database.getWordbooks().firstWhere(
        (b) => b.path == 'custom:activity-other',
      );
      queue = [...h.database.getWords(other.id), h.words.first];
      definition = PracticeRecoveryContext(
        sessionId: 'activity',
        title: 'Activity round',
        words: queue,
        shuffled: false,
      );
      await commit(answer(0));
      expectActivity(reviewed: 1, streak: 1);
      expect(
        h.state.learningGoalProgressReport!.laneDistribution.trackedCount,
        0,
      );
      expect(h.state.learningProgressReport.laneDistribution.trackedCount, 1);
    },
  );

  test(
    'report reads do not create ledger schema and retain session-only input',
    () async {
      int tables() => h.sql
          .select(
            "SELECT name FROM sqlite_master WHERE name='practice_daily_totals'",
          )
          .length;
      expect(tables(), 0);
      expectActivity(reviewed: 0, streak: 0);
      expect(tables(), 0);
      h.state.recordPracticeSession(
        title: 'Existing completed history',
        total: 5,
        remembered: 4,
        rememberedWords: const [],
        weakWords: const [],
      );
      expectActivity(reviewed: 5, streak: 1);
      expect(tables(), 0);
      await commit(answer(0));
      // The daily table includes the seeded five; never add history a second time.
      expectActivity(reviewed: 6, streak: 1);
    },
  );

  test(
    'continuous study is not truncated to completed-session history',
    () async {
      await prepare();
      h.sql.execute('BEGIN');
      for (var offset = 0; offset < 3000; offset++) {
        await insertDay(
          DateTime(today.year, today.month, today.day - offset),
          1,
        );
      }
      h.sql.execute('COMMIT');
      expect(h.state.practiceSessionHistory, isEmpty);
      expectActivity(reviewed: 1, streak: 3000);
    },
  );

  test(
    'uncovered completed days bridge history without double counting',
    () async {
      await prepare();
      await insertDay(today, 2);
      String key(DateTime at) =>
          '${at.year}-'
          '${at.month.toString().padLeft(2, '0')}-'
          '${at.day.toString().padLeft(2, '0')}';
      final completed = {
        key(today): 20,
        key(DateTime(today.year, today.month, today.day - 1)): 4,
        key(DateTime(today.year, today.month, today.day - 2)): 2,
        key(DateTime(today.year, today.month, today.day + 1)): 99,
      };
      final beforeVersion = h.sql
          .select('PRAGMA data_version')
          .single
          .values
          .single;
      final summary = h.database.learningActivitySummary(today, completed)!;
      expect(summary.reviewedToday, 2);
      expect(summary.currentStreakDays, 3);
      expect(
        h.sql.select('PRAGMA data_version').single.values.single,
        beforeVersion,
        reason: 'The reporting connection must not write any data',
      );
      await insertDay(DateTime(today.year, today.month, today.day - 1), 0);
      expect(
        h.database.learningActivitySummary(today, completed)!.currentStreakDays,
        1,
        reason:
            'A persisted zero day must override overlapping session history',
      );
    },
  );

  test(
    'restoring a backup reads its activity instead of the later totals',
    () async {
      await commit(answer(0));
      await h.state.closePracticePersistence();
      final path = await h.database.createSafetyBackup(
        reason: 'activity_report',
      );
      await commit(answer(1));
      expectActivity(reviewed: 2, streak: 1);
      final backup = (await h.state.listDatabaseBackups()).singleWhere(
        (item) => item.path == path,
      );
      // Release the fixture's independent connection before replacing the file.
      h.sql.dispose();
      try {
        expect(
          await h.state.restoreDatabaseBackup(backup),
          isTrue,
          reason: h.state.error,
        );
      } finally {
        h.sql = sqlite3.open(h.database.dbPath);
      }
      await h.state.selectWordbook(
        h.state.wordbooks.firstWhere((b) => b.id == h.words.first.wordbookId),
      );
      expectActivity(reviewed: 1, streak: 1);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      expect(h.state.learningGoal!.targetWordCount, 10);
    },
  );

  test(
    'future dates and zero-answer gaps do not extend the current streak',
    () async {
      await prepare();
      await insertDay(DateTime(today.year, today.month, today.day + 1), 8);
      await insertDay(DateTime(today.year, today.month, today.day - 1), 2);
      await insertDay(DateTime(today.year, today.month, today.day - 2), 1);
      await insertDay(DateTime(today.year, today.month, today.day - 3), 0);
      await insertDay(DateTime(today.year, today.month, today.day - 4), 9);
      expectActivity(reviewed: 0, streak: 2);
      await insertDay(today, 1);
      expectActivity(reviewed: 1, streak: 3);
      await insertDay(DateTime(today.year, today.month, today.day - 1), 0);
      expectActivity(reviewed: 1, streak: 1);
      await insertDay(today, 0);
      expectActivity(reviewed: 0, streak: 0);
    },
  );
}

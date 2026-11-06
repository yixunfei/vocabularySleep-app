import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/models/learning_today_plan_request.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan_preparation.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan_worker.dart';

void main() {
  late Directory root;
  late Database sql;
  late String path;
  final now = DateTime(2026, 11, 6, 12);
  LearningTodayPlanRequest request({int book = 1, String? databasePath}) =>
      LearningTodayPlanRequest(
        databasePath: databasePath ?? path,
        wordbookId: book,
        orderedIds: [4, 3, 2, 1, 4],
        progress: {
          1: WordMemoryProgress(wordId: 1, timesPlayed: 2, nextReview: now),
          2: WordMemoryProgress(wordId: 2, timesPlayed: 2, nextReview: now),
        },
        pendingAnswerCounts: {1: 1},
        now: now,
        revision: 7,
        goal: LearningGoal(
          targetWordCount: 10,
          createdAt: now,
          deadline: now.add(const Duration(days: 5)),
          dailyNewQuota: 2,
          dailyReviewLimit: 1,
        ),
      );
  setUp(() {
    root = Directory.systemTemp.createTempSync('today-preparation-');
    path = '${root.path}/source.db';
    sql = sqlite3.open(path);
    sql.execute(
      'CREATE TABLE words(id INTEGER PRIMARY KEY, wordbook_id INTEGER, '
      'word TEXT, meaning TEXT, entry_uid TEXT, primary_gloss TEXT, '
      'schema_version TEXT, sort_index INTEGER)',
    );
    sql.execute(
      'CREATE TABLE word_memory_events('
      'word_id INTEGER, event_kind TEXT, created_at TEXT)',
    );
    for (var id = 1; id <= 4; id++) {
      sql.execute('INSERT INTO words VALUES(?,1,?,NULL,NULL,NULL,NULL,?)', [
        id,
        'word$id',
        id,
      ]);
    }
    sql.execute('INSERT INTO word_memory_events VALUES(1,\'remembered\',?)', [
      now.toIso8601String(),
    ]);
    sql.execute('INSERT INTO word_memory_events VALUES(2,\'remembered\',?)', [
      now.subtract(const Duration(days: 1)).toIso8601String(),
    ]);
    sql.execute('INSERT INTO word_memory_events VALUES(2,\'played\',?)', [
      now.toIso8601String(),
    ]);
  });
  tearDown(() {
    sql.dispose();
    root.deleteSync(recursive: true);
  });

  test('request freezes mutable inputs', () {
    final ids = [1];
    final progress = {1: const WordMemoryProgress(wordId: 1)};
    final counts = {1: 2};
    final snapshot = LearningTodayPlanRequest(
      databasePath: path,
      wordbookId: 1,
      orderedIds: ids,
      progress: progress,
      pendingAnswerCounts: counts,
      now: now,
      revision: 7,
    );
    ids.clear();
    progress.clear();
    counts.clear();
    expect(snapshot.orderedIds, [1]);
    expect(snapshot.progress.keys, [1]);
    expect(snapshot.pendingAnswerCounts, {1: 2});
    expect(snapshot.orderedIds.clear, throwsUnsupportedError);
    expect(snapshot.progress.clear, throwsUnsupportedError);
    expect(snapshot.pendingAnswerCounts.clear, throwsUnsupportedError);
  });

  test(
    'isolate merges committed and pending counts and preserves queue',
    () async {
      final plan = await runLearningTodayPlanInBackground(request());
      expect(plan.newCompleted, 1); // Two answers equal total plays for word 1.
      expect(plan.reviewCompleted, 0);
      expect(plan.due.map((w) => w.id), [2]);
      expect(plan.fresh.map((w) => w.id), [4]);
      expect(plan.queue.map((w) => w.id), [2, 4]);
      expect(plan.generatedAt, now);
      expect(plan.revision, 7);
      expect(plan.wordbookId, 1);
      expect(plan.queue.clear, throwsUnsupportedError);
      expect(
        sql.select('SELECT COUNT(*) n FROM word_memory_events').single['n'],
        3,
      );
    },
  );

  test(
    'wrong book and missing source fail, then valid retry succeeds',
    () async {
      await expectLater(
        runLearningTodayPlanInBackground(request(book: 2)),
        throwsStateError,
      );
      final missing = '${root.path}/missing.db';
      await expectLater(
        runLearningTodayPlanInBackground(request(databasePath: missing)),
        throwsA(isA<SqliteException>()),
      );
      expect(File(missing).existsSync(), false);
      expect(
        (await runLearningTodayPlanInBackground(request())).queue,
        hasLength(2),
      );
    },
  );

  test('initially obsolete request never starts', () async {
    expect(
      await prepareLearningTodayPlan(
        request(),
        isCurrent: () => false,
        run: (_) => throw StateError('must not run'),
      ),
      isNull,
    );
  });

  test(
    'reverse completion rejects obsolete result and obsolete error',
    () async {
      final plan = await runLearningTodayPlanInBackground(request());
      var generation = 1;
      final old = Completer<LearningTodayPlan>();
      final pending = prepareLearningTodayPlan(
        request(),
        isCurrent: () => generation == 1,
        run: (_) => old.future,
      );
      generation = 2;
      expect(
        await prepareLearningTodayPlan(
          request(),
          isCurrent: () => generation == 2,
          run: (_) async => plan,
        ),
        same(plan),
      );
      old.complete(plan);
      expect(await pending, isNull);
      final failure = Completer<LearningTodayPlan>();
      final staleFailure = prepareLearningTodayPlan(
        request(),
        isCurrent: () => generation == 2,
        run: (_) => failure.future,
      );
      generation = 3;
      failure.completeError(StateError('obsolete'));
      expect(await staleFailure, isNull);
      await expectLater(
        prepareLearningTodayPlan(
          request(),
          isCurrent: () => true,
          run: (_) async => throw StateError('current'),
        ),
        throwsStateError,
      );
    },
  );
}

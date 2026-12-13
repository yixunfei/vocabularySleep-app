import 'dart:isolate';
import 'package:sqlite3/sqlite3.dart';
import '../../models/indexed_word_entries.dart';
import '../../models/learning_today_plan_request.dart';
import '../database_service_native.dart';
import 'learning_today_plan.dart';

/// Native file database only. Errors propagate; there is no UI-thread fallback.
Future<LearningTodayPlan> runLearningTodayPlanInBackground(
  LearningTodayPlanRequest request,
) => Isolate.run(() => _prepare(request));

LearningTodayPlan _prepare(LearningTodayPlanRequest request) {
  final sql = sqlite3.open(request.databasePath, mode: OpenMode.readOnly);
  try {
    sql.execute('PRAGMA query_only=ON');
    sql.execute('PRAGMA busy_timeout=5000');
    sql.execute('BEGIN');
    final database = AppDatabaseService.forPracticeWriter(
      sql,
      request.databasePath,
    );
    final counts = database.learningTodayAnswerCounts(
      request.wordbookId,
      request.now,
    );
    for (final entry in request.pendingAnswerCounts.entries) {
      counts.update(
        entry.key,
        (value) => value + entry.value,
        ifAbsent: () => entry.value,
      );
    }
    final scope = IndexedWordEntries(
      orderedIds: request.orderedIds,
      initialEntries: const [],
      loadIds: (ids) => database.getWordsLiteByIds(request.wordbookId, ids),
      loadHeadwords: (ids) =>
          database.getWordHeadwordsByIds(request.wordbookId, ids),
    );
    final plan = buildLearningTodayPlan(
      wordbookId: request.wordbookId,
      scope: scope,
      progress: request.progress,
      todayAnswerCounts: counts,
      now: request.now,
      revision: request.revision,
      scopeRevision: request.scopeRevision,
      goal: request.goal,
    );
    sql.execute('COMMIT');
    return plan;
  } finally {
    sql.dispose();
  }
}

part of 'database_service_native.dart';

extension LearningPlanQueries on AppDatabaseService {
  /// Bounded to one book; use the existing (word_id, created_at) index.
  Map<int, int> learningTodayAnswerCounts(int wordbookId, DateTime now) {
    if (!_initialized) return {};
    final start = DateTime(now.year, now.month, now.day);
    final end = DateTime(now.year, now.month, now.day + 1);
    return {
      for (final row in _db.select(
        '''
        SELECT e.word_id, COUNT(*) AS answer_count
        FROM words w JOIN word_memory_events e ON e.word_id = w.id
        WHERE w.wordbook_id = ? AND e.created_at >= ? AND e.created_at < ?
          AND e.event_kind IN ('remembered', 'weak')
        GROUP BY e.word_id
      ''',
        [wordbookId, start.toIso8601String(), end.toIso8601String()],
      ))
        row['word_id'] as int: row['answer_count'] as int,
    };
  }
}

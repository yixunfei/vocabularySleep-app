part of 'database_service_native.dart';

extension LearningPlanQueries on AppDatabaseService {
  /// Read the existing ledger only; a report must never create module tables.
  LearningActivitySummary? learningActivitySummary(
    DateTime now,
    Map<String, int> completedDays,
  ) {
    if (!_initialized ||
        _db
            .select(
              "SELECT 1 FROM sqlite_master WHERE type='table' "
              "AND name='practice_daily_totals'",
            )
            .isEmpty) {
      return null;
    }
    // A completed round can span several days. For overlapping days, the
    // committed ledger replaces the history count rather than adding to it.
    final history = completedDays.entries
        .where((day) => day.value > 0)
        .toList();
    final historySql = history.isEmpty
        ? 'SELECT NULL, 0 WHERE 0'
        : 'VALUES ${List.filled(history.length, '(?,?)').join(',')}';
    final today =
        '${now.year}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    final row = _db
        .select(
          '''
      WITH RECURSIVE history(date_key, reviewed) AS ($historySql),
      activity(date_key, reviewed) AS (
        SELECT date_key, reviewed FROM practice_daily_totals
        UNION ALL
        SELECT h.date_key, h.reviewed FROM history h
        WHERE NOT EXISTS (
          SELECT 1 FROM practice_daily_totals d WHERE d.date_key=h.date_key
        )
      ),
      anchor(day) AS (
        SELECT MAX(date_key) FROM activity
        WHERE reviewed>0 AND date_key IN (?, date(?, '-1 day'))
      ),
      streak(day) AS (
        SELECT day FROM anchor WHERE day IS NOT NULL
        UNION ALL
        SELECT date(day, '-1 day') FROM streak
        WHERE EXISTS (
          SELECT 1 FROM activity
          WHERE date_key=date(streak.day, '-1 day') AND reviewed>0
        )
      )
      SELECT (SELECT COUNT(*) FROM streak) AS streak_days,
        MAX(0, COALESCE((SELECT reviewed FROM activity WHERE date_key=?), 0))
          AS reviewed_today
      ''',
          [
            for (final day in history) ...[day.key, day.value],
            today,
            today,
            today,
          ],
        )
        .single;
    return LearningActivitySummary(
      currentStreakDays: row['streak_days'] as int,
      reviewedToday: row['reviewed_today'] as int,
    );
  }

  /// Prefer a bounded day scan; large daily histories keep the book-first path.
  Map<int, int> learningTodayAnswerCounts(int wordbookId, DateTime now) {
    if (!_initialized) return {};
    final start = DateTime(now.year, now.month, now.day);
    final end = DateTime(now.year, now.month, now.day + 1);
    if (_db.select(
      'SELECT 1 FROM words WHERE ${wordbookReadScope(_db, wordbookId)} LIMIT 1',
      [wordbookId],
    ).isEmpty) {
      return {};
    }
    final dates = [start.toIso8601String(), end.toIso8601String()];
    // Probe only the covering date index. Bound work even when other books
    // have a very large daily history; do not scan their full event payloads.
    const scanLimit = 4096;
    final dailyEvents =
        _db
                .select(
                  'SELECT COUNT(*) AS n FROM (SELECT 1 FROM word_memory_events '
                  'WHERE created_at>=? AND created_at<? LIMIT $scanLimit)',
                  dates,
                )
                .single['n']
            as int;
    final from = dailyEvents < scanLimit
        ? 'word_memory_events e CROSS JOIN words w ON e.word_id = w.id'
        : 'words w JOIN word_memory_events e ON e.word_id = w.id';
    return {
      for (final row in _db.select(
        '''
        SELECT e.word_id, COUNT(*) AS answer_count
        FROM $from
        WHERE ${wordbookReadScope(_db, wordbookId, tableAlias: 'w')} AND e.created_at >= ? AND e.created_at < ?
          AND e.event_kind IN ('remembered', 'weak')
        GROUP BY e.word_id
      ''',
        [wordbookId, ...dates],
      ))
        row['word_id'] as int: row['answer_count'] as int,
    };
  }
}

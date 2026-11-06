import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'practice_process_sandbox.dart';

Map<String, Object?> seedDenseTodayProgress(PracticeProcessSandbox sandbox) {
  final sql = sqlite3.open(sandbox.databasePath);
  try {
    final book =
        sql
                .select('SELECT DISTINCT wordbook_id FROM words')
                .single['wordbook_id']
            as int;
    final rows = sql.select('SELECT id,word FROM words ORDER BY sort_index,id');
    expect(rows, hasLength(50000));
    final ordered = [
      for (final row in rows)
        (
          row['id'] as int,
          sanitizeDisplayText(row['word'] as String).toLowerCase(),
        ),
    ];
    ordered.sort((a, b) => a.$2.compareTo(b.$2));
    final yesterday = DateTime.now()
        .subtract(const Duration(days: 1))
        .toUtc()
        .toIso8601String();
    sql.execute('BEGIN IMMEDIATE');
    try {
      sql.execute(
        '''INSERT INTO progress
        (word_id,times_played,times_correct,consecutive_correct,last_played,next_review)
        SELECT id,2,2,2,?,? FROM words WHERE wordbook_id=?''',
        [yesterday, yesterday, book],
      );
      expect(
        sql.select('SELECT COUNT(*) AS n FROM progress').single['n'],
        50000,
      );
      sql.execute('COMMIT');
    } catch (_) {
      sql.execute('ROLLBACK');
      rethrow;
    }
    return {
      'wordbookId': book,
      'syntheticProgressRows': 50000,
      'lastPlayedAndNextReviewUtc': yesterday,
      'expectedQueueIds': ordered.take(100).map((x) => x.$1).toList(),
      'expectedOverflow': 49900,
    };
  } finally {
    sql.dispose();
  }
}

part of 'native_practice_session_ledger.dart';

extension PracticeTaskOutboxConsumer on NativePracticeSessionLedger {
  /// Membership, copied content and acknowledgement share one SQLite commit.
  /// A receipt replay never inserts an acknowledged intent again.
  int consumeTaskOutbox({int limit = 64}) {
    if (limit < 1 || limit > 64) throw ArgumentError.value(limit);
    return _owned(() {
      final rows = db.select(
        'SELECT session_id, question_index, entry_json FROM practice_task_outbox ORDER BY rowid LIMIT ?',
        [limit],
      );
      if (rows.isEmpty) return 0;
      final book = db
          .select("SELECT id FROM wordbooks WHERE path='builtin:task'")
          .single;
      final keys =
          (jsonDecode(projections.getSetting('taskWords') ?? '[]') as List)
              .cast<String>()
              .toSet();
      for (final row in rows) {
        final entry = WordEntry.fromJsonMap(
          (jsonDecode(row['entry_json'] as String) as Map)
              .cast<String, Object?>(),
        );
        // Deleted/replaced source words are terminal; temporary words are allowed.
        final valid =
            entry.id == null ||
            entry.id! <= 0 ||
            db.select('SELECT 1 FROM words WHERE id=? AND wordbook_id=?', [
              entry.id,
              entry.wordbookId,
            ]).isNotEmpty;
        if (valid) {
          keys.add(entry.collectionReferenceKey);
          projections.upsertWord(book['id'] as int, entry.toPayload());
        }
        db.execute(
          'DELETE FROM practice_task_outbox WHERE session_id=? AND question_index=?',
          [row['session_id'], row['question_index']],
        );
      }
      projections.setSetting('taskWords', jsonEncode(keys.toList()..sort()));
      return rows.length;
    });
  }
}

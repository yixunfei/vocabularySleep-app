import 'package:sqlite3/sqlite3.dart';

/// Explicit module migration; does not alter the application's user_version.
void preparePracticeSessionLedger(Database db) {
  db.select('SELECT word_id, times_played FROM progress LIMIT 0');
  db.select('SELECT id, wordbook_id FROM words LIMIT 0');
  db.select('SELECT key, value FROM settings LIMIT 0');
  db.select('SELECT word_id, quality FROM word_memory_events LIMIT 0');
  db.execute('''
    CREATE TABLE IF NOT EXISTS practice_ledger_version(version INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS practice_writer_lease(
      id INTEGER PRIMARY KEY CHECK(id=1), owner TEXT NOT NULL,
      writing INTEGER NOT NULL DEFAULT 0 CHECK(writing IN (0,1)));
    CREATE TABLE IF NOT EXISTS practice_sessions(
      session_id TEXT PRIMARY KEY, title TEXT NOT NULL, queue_json TEXT NOT NULL,
      total INTEGER NOT NULL,
      cursor INTEGER NOT NULL DEFAULT 0, remembered INTEGER NOT NULL DEFAULT 0);
    CREATE TABLE IF NOT EXISTS practice_session_queue(
      session_id TEXT NOT NULL, question_index INTEGER NOT NULL, word_id INTEGER,
      PRIMARY KEY(session_id, question_index));
    CREATE TABLE IF NOT EXISTS practice_answer_receipts(
      session_id TEXT NOT NULL, question_index INTEGER NOT NULL,
      payload TEXT NOT NULL, PRIMARY KEY(session_id, question_index));
    CREATE TABLE IF NOT EXISTS practice_task_outbox(
      session_id TEXT NOT NULL, question_index INTEGER NOT NULL,
      entry_json TEXT NOT NULL, PRIMARY KEY(session_id, question_index));
    CREATE TABLE IF NOT EXISTS practice_session_recovery(
      session_id TEXT PRIMARY KEY, format_version INTEGER NOT NULL,
      definition_json TEXT NOT NULL, view_json TEXT NOT NULL,
      status TEXT NOT NULL CHECK(status IN ('active','paused','completed','abandoned')),
      created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS practice_daily_totals(
      date_key TEXT PRIMARY KEY, reviewed INTEGER NOT NULL,
      remembered INTEGER NOT NULL, sessions INTEGER NOT NULL);
  ''');
  final versions = db.select('SELECT version FROM practice_ledger_version');
  if (versions.isEmpty) {
    db.execute('INSERT INTO practice_ledger_version VALUES (2)');
  } else if (versions.length != 1 ||
      ![1, 2].contains(versions.single['version'])) {
    throw StateError('Unsupported practice ledger version');
  }
  db.execute('UPDATE practice_ledger_version SET version=2');
  for (final table in ['settings', 'progress', 'word_memory_events']) {
    for (final operation in ['INSERT', 'UPDATE', 'DELETE']) {
      const keys = "('practiceDashboard','rememberedWords','taskWords')";
      final filter = table != 'settings'
          ? ''
          : switch (operation) {
              'UPDATE' => ' AND (OLD.key IN $keys OR NEW.key IN $keys)',
              'DELETE' => ' AND OLD.key IN $keys',
              _ => ' AND NEW.key IN $keys',
            };
      db.execute(
        '''CREATE TRIGGER IF NOT EXISTS practice_fence_${table}_$operation
        BEFORE $operation ON $table
        WHEN EXISTS(SELECT 1 FROM practice_writer_lease WHERE writing=0)$filter
        BEGIN SELECT RAISE(ABORT, 'Practice writer owns these projections'); END''',
      );
    }
  }
}

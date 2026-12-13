part of 'lexicon_practice_content_store_v2.dart';

void _ensurePracticeContentSchema(Database db) {
  if (!db.autocommit) {
    throw StateError('Snapshot initialization requires idle DB');
  }
  db.execute('BEGIN IMMEDIATE');
  try {
    db.execute('''
      CREATE TABLE IF NOT EXISTS v2_practice_content_meta(version INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS v2_practice_content_snapshots(
        snapshot_id TEXT PRIMARY KEY,
        wordbook_id INTEGER NOT NULL REFERENCES wordbooks(id),
        item_count INTEGER NOT NULL CHECK(item_count BETWEEN 1 AND 50000),
        created_at TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS v2_practice_content_items(
        snapshot_id TEXT NOT NULL REFERENCES v2_practice_content_snapshots(snapshot_id),
        question_index INTEGER NOT NULL CHECK(question_index>=0),
        word_id INTEGER NOT NULL,study_id TEXT NOT NULL,
        package_id TEXT NOT NULL REFERENCES v2_content_packages(package_id),
        revision TEXT NOT NULL,ordinal INTEGER NOT NULL CHECK(ordinal>0),
        gloss_language TEXT NOT NULL,
        overlay_version INTEGER NOT NULL CHECK(overlay_version>=0),
        overlay_revision TEXT,overlay_event_id TEXT REFERENCES v2_mutations(event_id),
        PRIMARY KEY(snapshot_id,question_index),
        FOREIGN KEY(word_id,study_id) REFERENCES v2_study_items(local_id,study_id),
        CHECK((overlay_version=0 AND overlay_revision IS NULL AND overlay_event_id IS NULL)
          OR (overlay_version>0 AND overlay_revision IS NOT NULL AND overlay_event_id IS NOT NULL)));
      CREATE TABLE IF NOT EXISTS v2_practice_session_content(
        session_id TEXT PRIMARY KEY REFERENCES practice_session_recovery(session_id),
        snapshot_id TEXT NOT NULL REFERENCES v2_practice_content_snapshots(snapshot_id));
      CREATE TABLE IF NOT EXISTS v2_practice_content_forks(
        request_id TEXT PRIMARY KEY,
        source_session_id TEXT NOT NULL REFERENCES practice_session_recovery(session_id),
        source_snapshot_id TEXT NOT NULL REFERENCES v2_practice_content_snapshots(snapshot_id),
        source_cursor INTEGER NOT NULL,
        subset TEXT NOT NULL CHECK(subset IN ('all','remembered','reinforce')),
        snapshot_id TEXT NOT NULL UNIQUE REFERENCES v2_practice_content_snapshots(snapshot_id));
      CREATE TABLE IF NOT EXISTS v2_practice_launches(
        session_id TEXT PRIMARY KEY REFERENCES practice_session_recovery(session_id),
        cursor_json TEXT NOT NULL);
    ''');
    final versions = db.select('SELECT version FROM v2_practice_content_meta');
    if (versions.isEmpty) {
      db.execute('INSERT INTO v2_practice_content_meta VALUES (1)');
    } else if (versions.length != 1 ||
        ![1, 2].contains(versions.single['version'])) {
      throw StateError('Unsupported practice content snapshot schema');
    }
    if (versions.isEmpty || versions.single['version'] == 1) {
      // Existing format3 definitions omit scope and retain wordbook semantics.
      db.execute('''
        ALTER TABLE v2_practice_content_snapshots ADD COLUMN scope_kind TEXT
          NOT NULL DEFAULT 'wordbook' CHECK(scope_kind IN ('wordbook','explicitQueue'));
        ALTER TABLE v2_practice_content_snapshots ADD COLUMN capture_request_id TEXT;
        CREATE UNIQUE INDEX v2_practice_capture_request
          ON v2_practice_content_snapshots(capture_request_id);
        UPDATE v2_practice_content_meta SET version=2;
      ''');
    }
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  }
}

part of 'rollback_practice_content_store_v2.dart';

const _captureSessionColumns = {
  'lexicon_rollback_capture_session_meta': ['version'],
  'lexicon_rollback_capture_requests': ['snapshot_id', 'request_id'],
  'lexicon_rollback_capture_sessions': ['session_id', 'snapshot_id'],
  'lexicon_rollback_capture_launches': ['session_id', 'cursor_json'],
  'lexicon_rollback_capture_forks': [
    'request_id',
    'source_session_id',
    'source_snapshot_id',
    'source_cursor',
    'subset',
    'snapshot_id',
  ],
};

void _prepareRollbackCaptureSessions(Database db) {
  final names = db
      .select("SELECT name FROM sqlite_master WHERE type='table'")
      .map((row) => row['name'])
      .where(_captureSessionColumns.containsKey)
      .toSet();
  if (names.isNotEmpty && names.length != _captureSessionColumns.length) {
    throw StateError('Incomplete rollback capture session schema');
  }
  if (names.isEmpty) {
    db.execute('''
      CREATE TABLE lexicon_rollback_capture_session_meta(version INTEGER NOT NULL CHECK(version=1));
      INSERT INTO lexicon_rollback_capture_session_meta VALUES(1);
      CREATE TABLE lexicon_rollback_capture_requests(
        snapshot_id TEXT PRIMARY KEY REFERENCES lexicon_rollback_capture_snapshots(snapshot_id),
        request_id TEXT NOT NULL UNIQUE);
      INSERT INTO lexicon_rollback_capture_requests SELECT snapshot_id,snapshot_id FROM lexicon_rollback_capture_snapshots;
      CREATE TABLE lexicon_rollback_capture_sessions(
        session_id TEXT PRIMARY KEY REFERENCES practice_session_recovery(session_id),
        snapshot_id TEXT NOT NULL REFERENCES lexicon_rollback_capture_snapshots(snapshot_id));
      CREATE TABLE lexicon_rollback_capture_launches(
        session_id TEXT PRIMARY KEY REFERENCES practice_session_recovery(session_id),cursor_json TEXT NOT NULL);
      CREATE TABLE lexicon_rollback_capture_forks(
        request_id TEXT PRIMARY KEY,
        source_session_id TEXT NOT NULL REFERENCES practice_session_recovery(session_id),
        source_snapshot_id TEXT NOT NULL REFERENCES lexicon_rollback_capture_snapshots(snapshot_id),
        source_cursor INTEGER NOT NULL,subset TEXT NOT NULL CHECK(subset IN ('all','remembered','reinforce')),
        snapshot_id TEXT NOT NULL UNIQUE REFERENCES lexicon_rollback_capture_snapshots(snapshot_id));
    ''');
  }
  final versions = db.select(
    'SELECT version FROM lexicon_rollback_capture_session_meta',
  );
  if (versions.length != 1 || versions.single['version'] != 1) {
    throw StateError('Unsupported rollback capture session schema');
  }
  for (final entry in _captureSessionColumns.entries) {
    final columns = db
        .select('PRAGMA table_xinfo(${entry.key})')
        .map((r) => r['name'])
        .toList();
    if (jsonEncode(columns) != jsonEncode(entry.value)) {
      throw StateError('Unknown rollback capture session columns');
    }
  }
}

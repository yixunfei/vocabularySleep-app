part of 'lexicon_legacy_rollback_v2.dart';

const _rollbackRelationTables = {
  'lexicon_rollback_scope_meta',
  'lexicon_rollback_study_items',
  'lexicon_rollback_retired_words',
  'lexicon_rollback_collection_members',
};
const _rollbackRelationObjects = {
  'v2_wordbook_scope',
  'lexicon_rollback_identity_guard',
};

bool _rollbackHasTable(Database db, String name) => db.select(
  "SELECT 1 FROM sqlite_master WHERE type='table' AND name=?",
  [name],
).isNotEmpty;

void _validateRollbackSourceRelations(Database db) {
  for (final name in {
    ..._rollbackRelationTables,
    ..._rollbackPracticeTables,
    ...rollbackPracticeCaptureTables,
  }) {
    if (_rollbackHasTable(db, name)) {
      throw StateError('Rollback relation namespace already exists');
    }
  }
  for (final entry in {
    'v2_app_retired_words': ['word_id', 'retired_generation'],
    'v2_collection_members': ['collection_wordbook_id', 'study_id', 'word_id'],
  }.entries) {
    if (!_rollbackHasTable(db, entry.key)) continue;
    final columns = db
        .select('PRAGMA table_xinfo(${_rq(entry.key)})')
        .map((r) => r['name'])
        .toList();
    if (jsonEncode(columns) != jsonEncode(entry.value)) {
      throw StateError('Unknown rollback relationship columns');
    }
  }
  if (_rollbackHasTable(db, 'v2_collection_members')) {
    final meta = db.select('SELECT version FROM v2_collection_meta');
    if (meta.length != 1 ||
        meta.single['version'] != 1 ||
        db.select(
          '''SELECT 1 FROM v2_collection_members m
      JOIN wordbooks b ON b.id=m.collection_wordbook_id JOIN words w ON w.id=m.word_id
      WHERE b.path NOT IN ('builtin:task','builtin:favorites') OR w.wordbook_id=m.collection_wordbook_id
      OR EXISTS(SELECT 1 FROM words c WHERE c.wordbook_id=m.collection_wordbook_id AND c.entry_uid=m.study_id) LIMIT 1''',
        ).isNotEmpty) {
      throw StateError('Invalid rollback reference collection');
    }
  }
  if (db.select(
    '''SELECT 1 FROM v2_app_retired_words t JOIN words w ON w.id=t.word_id
    JOIN v2_app_books b ON b.wordbook_id=w.wordbook_id
    WHERE t.retired_generation<1 OR t.retired_generation>b.generation LIMIT 1''',
  ).isNotEmpty) {
    throw StateError('Invalid rollback retirement generation');
  }
  final hasScope = db
      .select(
        "SELECT 1 FROM sqlite_master WHERE type='view' AND name='v2_wordbook_scope'",
      )
      .isNotEmpty;
  if ((_rollbackHasTable(db, 'v2_collection_members') && !hasScope) ||
      (hasScope &&
          jsonEncode(_rollbackVisibleScope(db)) !=
              jsonEncode(_rollbackSourceScope(db)))) {
    throw StateError('Source visible membership disagrees with relationships');
  }
}

void _createRollbackRelations(Database source, Database target) {
  target.execute(
    '''CREATE TABLE lexicon_rollback_scope_meta(version INTEGER NOT NULL);
    INSERT INTO lexicon_rollback_scope_meta VALUES(1);
    CREATE TABLE lexicon_rollback_study_items(
      word_id INTEGER PRIMARY KEY REFERENCES words(id),study_id TEXT NOT NULL UNIQUE,
      UNIQUE(word_id,study_id));
    CREATE TABLE lexicon_rollback_retired_words(
      word_id INTEGER PRIMARY KEY REFERENCES lexicon_rollback_study_items(word_id),
      retired_generation INTEGER NOT NULL CHECK(retired_generation>0));
    CREATE TABLE lexicon_rollback_collection_members(
      collection_wordbook_id INTEGER NOT NULL REFERENCES wordbooks(id),study_id TEXT NOT NULL,
      word_id INTEGER NOT NULL REFERENCES words(id),
      PRIMARY KEY(collection_wordbook_id,study_id),UNIQUE(collection_wordbook_id,word_id),
      FOREIGN KEY(word_id,study_id) REFERENCES lexicon_rollback_study_items(word_id,study_id));
    CREATE TRIGGER lexicon_rollback_collection_special_insert
      BEFORE INSERT ON lexicon_rollback_collection_members WHEN NOT EXISTS(
        SELECT 1 FROM wordbooks WHERE id=NEW.collection_wordbook_id AND path IN ('builtin:task','builtin:favorites'))
      BEGIN SELECT RAISE(ABORT,'Reference membership requires special collection'); END;
    CREATE TRIGGER lexicon_rollback_collection_special_update
      BEFORE UPDATE OF collection_wordbook_id ON lexicon_rollback_collection_members WHEN NOT EXISTS(
        SELECT 1 FROM wordbooks WHERE id=NEW.collection_wordbook_id AND path IN ('builtin:task','builtin:favorites'))
      BEGIN SELECT RAISE(ABORT,'Reference membership requires special collection'); END;
    $lexiconRollbackIdentityGuardSqlV2;
    CREATE TRIGGER lexicon_rollback_study_insert BEFORE INSERT ON lexicon_rollback_study_items
      WHEN NOT EXISTS(SELECT 1 FROM words WHERE id=NEW.word_id AND entry_uid=NEW.study_id)
      BEGIN SELECT RAISE(ABORT,'Rollback study identity mismatch'); END;
    CREATE TRIGGER lexicon_rollback_study_update BEFORE UPDATE ON lexicon_rollback_study_items
      WHEN NOT EXISTS(SELECT 1 FROM words WHERE id=NEW.word_id AND entry_uid=NEW.study_id)
      BEGIN SELECT RAISE(ABORT,'Rollback study identity mismatch'); END;
    CREATE VIEW v2_wordbook_scope AS
      SELECT wordbook_id,id AS word_id FROM words WHERE id NOT IN (SELECT word_id FROM lexicon_rollback_retired_words)
      UNION ALL SELECT collection_wordbook_id,word_id FROM lexicon_rollback_collection_members;
  ''',
  );
  for (final row in source.select(
    'SELECT word_id,study_id FROM v2_app_word_refs ORDER BY word_id',
  )) {
    target.execute(
      'INSERT INTO lexicon_rollback_study_items VALUES(?,?)',
      row.values.toList(),
    );
  }
  for (final row in source.select(
    'SELECT word_id,retired_generation FROM v2_app_retired_words ORDER BY word_id',
  )) {
    target.execute(
      'INSERT INTO lexicon_rollback_retired_words VALUES(?,?)',
      row.values.toList(),
    );
  }
  if (_rollbackHasTable(source, 'v2_collection_members')) {
    for (final row in source.select(
      'SELECT rowid,collection_wordbook_id,study_id,word_id FROM v2_collection_members ORDER BY rowid',
    )) {
      target.execute(
        'INSERT INTO lexicon_rollback_collection_members(rowid,collection_wordbook_id,study_id,word_id) VALUES(?,?,?,?)',
        row.values.toList(),
      );
    }
  }
}

void _verifyRollbackRelations(Database source, Database target) {
  for (final pair in [
    (
      'v2_app_word_refs',
      'lexicon_rollback_study_items',
      'word_id,study_id',
      'word_id',
    ),
    (
      'v2_app_retired_words',
      'lexicon_rollback_retired_words',
      'word_id,retired_generation',
      'word_id',
    ),
    (
      'v2_collection_members',
      'lexicon_rollback_collection_members',
      'rowid,collection_wordbook_id,study_id,word_id',
      'rowid',
    ),
  ]) {
    final original = _rollbackHasTable(source, pair.$1)
        ? source
              .select('SELECT ${pair.$3} FROM ${pair.$1} ORDER BY ${pair.$4}')
              .map((r) => r.values.toList())
              .toList()
        : [];
    final restored = target
        .select('SELECT ${pair.$3} FROM ${pair.$2} ORDER BY ${pair.$4}')
        .map((r) => r.values.toList())
        .toList();
    if (jsonEncode(original) != jsonEncode(restored)) {
      throw StateError('Rollback relationship identity changed');
    }
  }
  if (jsonEncode(_rollbackSourceScope(source)) !=
      jsonEncode(_rollbackVisibleScope(target))) {
    throw StateError('Rollback visible membership changed');
  }
}

List<List<Object?>> _rollbackSourceScope(Database source) {
  final sql =
      'SELECT wordbook_id,id AS word_id FROM words WHERE id NOT IN (SELECT word_id FROM v2_app_retired_words)'
      '${_rollbackHasTable(source, 'v2_collection_members') ? ' UNION ALL SELECT collection_wordbook_id,word_id FROM v2_collection_members' : ''} ORDER BY wordbook_id,word_id';
  return source.select(sql).map((r) => r.values.toList()).toList();
}

List<List<Object?>> _rollbackVisibleScope(Database db) => db
    .select(
      'SELECT wordbook_id,word_id FROM v2_wordbook_scope ORDER BY wordbook_id,word_id',
    )
    .map((r) => r.values.toList())
    .toList();

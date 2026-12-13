part of 'lexicon_legacy_write_guard_v2.dart';

const lexiconRollbackIdentityGuardSqlV2 =
    '''CREATE TRIGGER lexicon_rollback_identity_guard BEFORE UPDATE OF id,entry_uid ON words
      WHEN EXISTS(SELECT 1 FROM lexicon_rollback_study_items s WHERE s.word_id=OLD.id
        AND (NEW.id!=OLD.id OR NEW.entry_uid IS NOT s.study_id))
      BEGIN SELECT RAISE(ABORT,'Rollback study identity must be retained'); END''';

/// An audited standard legacy schema on one isolated writer connection.
/// Unknown lexical DDL or side effects require the original full write guard.
class LexiconLegacyWriteScopeV2 {
  LexiconLegacyWriteScopeV2._(
    this._db,
    this._version,
    this._changes,
    this._domains,
    this._sequences,
  );

  final Database _db;
  final _LegacyWriteVersion _version;
  final Map<String, Object?> _domains;
  final String _sequences;
  int _changes;

  static LexiconLegacyWriteScopeV2? review(Database db) {
    if (db.autocommit || _pragma(db, 'foreign_keys') != 1) {
      throw StateError('Legacy write scope requires a foreign-key snapshot');
    }
    if (!_hasStandardWriteSchema(db)) return null;
    return LexiconLegacyWriteScopeV2._(
      db,
      _readVersion(db),
      _totalChanges(db),
      _protectedDomains(auditLexiconShadowInputV2(db)),
      _protectedSequences(db),
    );
  }

  /// Compare all non-lexical tables and allocation rows at the final audit.
  void verifyFinal(Database db, Map<String, Object?> applicationAudit) {
    _requireCurrent(db);
    if (jsonEncode(_domains) !=
            jsonEncode(_protectedDomains(applicationAudit)) ||
        _sequences != _protectedSequences(db)) {
      throw StateError('Legacy rollback changed protected application data');
    }
  }

  void _requireCurrent(Database db) {
    _requireVersion(db);
    if (_totalChanges(db) != _changes) {
      throw StateError('Legacy rollback connection changed outside its writer');
    }
  }

  void _advance(Database db) {
    _requireVersion(db);
    _changes = _totalChanges(db);
  }

  void _requireVersion(Database db) {
    if (!identical(db, _db) ||
        db.autocommit ||
        !_hasOnlyMainDatabase(db) ||
        _readVersion(db) != _version) {
      throw StateError('Legacy rollback write scope changed');
    }
  }
}

Map<String, Object?> _protectedDomains(Map<String, Object?> audit) => {
  for (final row in (audit['tables'] as Map).entries)
    if (row.key != 'words' &&
        row.key != 'sqlite_sequence' &&
        !_knownFields.containsKey(row.key))
      row.key as String: row.value,
};

String _protectedSequences(Database db) => jsonEncode([
  for (final row in db.select(
    'SELECT rowid,name,seq FROM sqlite_sequence ORDER BY rowid',
  ))
    if (!_sequences.contains(row['name'])) row.values.toList(),
]);

typedef _LegacyWriteVersion = ({
  int data,
  int schema,
  int tempSchema,
  int user,
  int application,
  int foreignKeys,
});

_LegacyWriteVersion _readVersion(Database db) => (
  data: _pragma(db, 'main.data_version'),
  schema: _pragma(db, 'main.schema_version'),
  tempSchema: _pragma(db, 'temp.schema_version'),
  user: _pragma(db, 'main.user_version'),
  application: _pragma(db, 'main.application_id'),
  foreignKeys: _pragma(db, 'foreign_keys'),
);

int _pragma(Database db, String name) =>
    db.select('PRAGMA $name').single.values.single as int;

int _totalChanges(Database db) =>
    db.select('SELECT total_changes()').single.values.single as int;

bool _hasOnlyMainDatabase(Database db) => db
    .select('PRAGMA database_list')
    .every((r) => r['name'] == 'main' || r['name'] == 'temp');

const _lexicalTablesSql =
    "'words','word_fields','word_field_styles','word_field_tags','word_field_media'";
const _lexicalDdlSql =
    'SELECT type,name,sql FROM main.sqlite_schema '
    "WHERE type IN ('table','index') AND tbl_name COLLATE NOCASE IN ($_lexicalTablesSql) "
    'ORDER BY type,name';

// The same schema constructor creates the five ordinary, non-REPLACE tables
// and their simple indexes. Compare exact DDL, including additional indexes.
final _standardLexicalDdl = () {
  final reference = sqlite3.openInMemory();
  try {
    createApplicationSchema(reference);
    return _lexicalDdl(reference);
  } finally {
    reference.dispose();
  }
}();

String _lexicalDdl(Database db) => jsonEncode([
  for (final row in db.select(_lexicalDdlSql)) row.values.toList(),
]);

bool _hasStandardWriteSchema(Database db) {
  if (!_hasOnlyMainDatabase(db) ||
      db.select('SELECT 1 FROM sqlite_temp_schema LIMIT 1').isNotEmpty ||
      _lexicalDdl(db) != _standardLexicalDdl) {
    return false;
  }
  final triggers = db.select(
    '''SELECT sql FROM main.sqlite_schema
    WHERE type='trigger' AND tbl_name COLLATE NOCASE IN ($_lexicalTablesSql)''',
  );
  if (triggers.any((r) => r['sql'] != lexiconRollbackIdentityGuardSqlV2)) {
    return false;
  }
  // The writer never changes words.id or deletes a words row. The only
  // cascading deletion may be from an explicitly deleted field to its own
  // canonical style, tag and media rows. Other actions cannot mutate data.
  final references = db.select('''
    SELECT t.name AS child, f."table" AS parent, f."from" AS child_key,
           f."to" AS parent_key, f.on_update, f.on_delete
    FROM main.sqlite_schema t, pragma_foreign_key_list(t.name, 'main') f
    WHERE t.type='table' AND f."table" COLLATE NOCASE IN ($_lexicalTablesSql)
  ''');
  const checksOnly = {'NO ACTION', 'RESTRICT'};
  return references.every((r) {
    final parent = (r['parent'] as String).toLowerCase();
    final key = (r['parent_key'] as String?)?.toLowerCase();
    if (parent == 'words' && key == 'id') return true;
    if (!checksOnly.contains(r['on_update'])) return false;
    if (checksOnly.contains(r['on_delete'])) return true;
    return parent == 'word_fields' &&
        key == 'id' &&
        const {
          'word_field_styles',
          'word_field_tags',
          'word_field_media',
        }.contains(r['child']) &&
        r['child_key'] == 'word_field_id' &&
        r['on_delete'] == 'CASCADE';
  });
}

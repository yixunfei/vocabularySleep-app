part of 'lexicon_shadow_preparation_v2.dart';

const _adoptionBookTableSql = '''CREATE TABLE v2_shadow_adoption_books(
      old_book_id INTEGER PRIMARY KEY REFERENCES wordbooks(id),
      book_id TEXT,package_id TEXT,gloss_language TEXT,expected INTEGER NOT NULL,
      status TEXT NOT NULL CHECK(status IN ('pending','writing','adopted','retained')),reason TEXT NOT NULL,
      processed INTEGER NOT NULL CHECK(processed>=0 AND processed<=expected))''';

const _adoptionWriteTables =
    "'words','word_fields','word_field_styles','word_field_tags','word_field_media',"
    "'v2_study_items','v2_overlays','v2_mutations','v2_app_word_refs','v2_shadow_adoption_books'";

String _adoptionWriteDdl(Database db) => jsonEncode([
  for (final row in db.select('''
    SELECT type,name,tbl_name,sql FROM main.sqlite_schema
    WHERE tbl_name COLLATE NOCASE IN ($_adoptionWriteTables)
    ORDER BY type,name
  '''))
    row.values.toList(),
]);

final _standardAdoptionWriteDdl = () {
  final reference = sqlite3.openInMemory();
  try {
    createApplicationSchema(reference);
    reference.execute('''
      PRAGMA foreign_keys=ON;
      PRAGMA user_version=$applicationSchemaVersion;
      CREATE TABLE lexicon_isolation_meta(singleton INTEGER, version INTEGER);
      INSERT INTO lexicon_isolation_meta VALUES(1,1);
    ''');
    prepareLexiconLegacyAdoptionV2(reference);
    reference.execute(_adoptionBookTableSql);
    return _adoptionWriteDdl(reference);
  } finally {
    reference.dispose();
  }
}();

/// Valid only on the connection and database version already fully audited.
/// The reviewed DDL limits word writes to their own rows, children and new
/// references, so each transaction can audit just its changed projections.
final class _AdoptionWriteScope {
  _AdoptionWriteScope._(this.db, this.version);

  final Database db;
  final List<Object?> version;

  static _AdoptionWriteScope? review(Database db) {
    if (db.autocommit ||
        _adoptionPragma(db, 'foreign_keys') != 1 ||
        !_onlyAdoptionDatabases(db) ||
        db.select('SELECT 1 FROM sqlite_temp_schema LIMIT 1').isNotEmpty ||
        _adoptionWriteDdl(db) != _standardAdoptionWriteDdl ||
        !_hasLocalAdoptionForeignKeys(db)) {
      return null;
    }
    return _AdoptionWriteScope._(db, _adoptionWriteVersion(db));
  }

  void requireCurrent() {
    if (db.autocommit ||
        !_onlyAdoptionDatabases(db) ||
        jsonEncode(_adoptionWriteVersion(db)) != jsonEncode(version)) {
      throw StateError('Reference adoption write scope changed');
    }
  }
}

int _adoptionPragma(Database db, String name) =>
    db.select('PRAGMA $name').single.values.single as int;

List<Object?> _adoptionWriteVersion(Database db) => [
  for (final name in [
    'main.data_version',
    'main.schema_version',
    'temp.schema_version',
    'main.user_version',
    'main.application_id',
    'foreign_keys',
  ])
    _adoptionPragma(db, name),
];

bool _onlyAdoptionDatabases(Database db) => db
    .select('PRAGMA database_list')
    .every((r) => r['name'] == 'main' || r['name'] == 'temp');

bool _hasLocalAdoptionForeignKeys(Database db) {
  const checksOnly = {'NO ACTION', 'RESTRICT'};
  return db
      .select('''
    SELECT t.name AS child,f."table" AS parent,f."from" AS child_key,
           f."to" AS parent_key,f.on_update,f.on_delete
    FROM main.sqlite_schema t,pragma_foreign_key_list(t.name,'main') f
    WHERE t.type='table' AND f."table" COLLATE NOCASE IN ($_adoptionWriteTables)
  ''')
      .every((row) {
        final parent = (row['parent'] as String).toLowerCase();
        // The batch updates neither words.id (including implicit FK references to
        // that primary key) nor deletes words. Other mutable columns are checked.
        final key = (row['parent_key'] as String?)?.toLowerCase();
        if (parent == 'words' && (key == 'id' || key == null)) return true;
        if (!checksOnly.contains(row['on_update'])) return false;
        if (checksOnly.contains(row['on_delete'])) return true;
        return parent == 'word_fields' &&
            key == 'id' &&
            const {
              'word_field_styles',
              'word_field_tags',
              'word_field_media',
            }.contains(row['child']) &&
            row['child_key'] == 'word_field_id' &&
            row['on_delete'] == 'CASCADE';
      });
}

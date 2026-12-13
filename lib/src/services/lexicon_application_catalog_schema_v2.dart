part of 'lexicon_application_catalog_v2.dart';

const _wordUpdateGuardSql =
    '''CREATE TRIGGER IF NOT EXISTS v2_app_guard_words_update
BEFORE UPDATE ON words WHEN EXISTS(SELECT 1 FROM v2_app_word_refs WHERE word_id=OLD.id)
BEGIN SELECT RAISE(ABORT,'v2 content requires application catalog transaction'); END''';

void _ensureApplicationCatalog(
  Database db, {
  bool compactNewCatalog = false,
  bool compactReferences = false,
}) {
  if (!db.autocommit) {
    throw StateError('Catalog initialization requires idle connection');
  }
  db.execute('BEGIN IMMEDIATE');
  try {
    db.execute(
      'CREATE TABLE IF NOT EXISTS v2_app_catalog_meta(version INTEGER NOT NULL)',
    );
    final version = db.select('SELECT version FROM v2_app_catalog_meta');
    var createReferenceView = false;
    if (version.isEmpty) {
      verifyLexiconReferenceLayout(db, null);
      final empty = db.select('SELECT 1 FROM words LIMIT 1').isEmpty;
      if (compactReferences && (!compactNewCatalog || !empty)) {
        throw StateError('Projected references require a new empty catalog');
      }
      if (compactNewCatalog && empty) _omitUnusedSearchIndexes(db);
      createReferenceView = compactReferences;
      db.execute('INSERT INTO v2_app_catalog_meta VALUES (?)', [
        createReferenceView ? lexiconProjectedReferenceCatalogVersion : 2,
      ]);
    } else if (version.length != 1 ||
        !{
          1,
          2,
          lexiconProjectedReferenceCatalogVersion,
        }.contains(version.single['version'])) {
      throw StateError('Unsupported lexicon application catalog');
    } else {
      final existing = version.single['version'];
      verifyLexiconReferenceLayout(db, existing);
      if (compactReferences &&
          existing != lexiconProjectedReferenceCatalogVersion) {
        throw StateError('Projected references require a new empty catalog');
      }
      if (!compactNewCatalog &&
          existing == lexiconProjectedReferenceCatalogVersion) {
        throw StateError(
          'Legacy adoption requires a materialized reference catalog',
        );
      }
    }
    db.execute(
      '''CREATE TABLE IF NOT EXISTS v2_app_books(
      book_id TEXT PRIMARY KEY,wordbook_id INTEGER NOT NULL UNIQUE REFERENCES wordbooks(id),
      package_id TEXT NOT NULL,gloss_language TEXT NOT NULL,generation INTEGER NOT NULL,
      FOREIGN KEY(book_id,package_id) REFERENCES v2_content_packages(book_id,package_id))''',
    );
    db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS v2_study_local_identity ON v2_study_items(local_id,study_id)',
    );
    db.execute(
      '''CREATE TABLE IF NOT EXISTS v2_app_word_refs(
      word_id INTEGER PRIMARY KEY REFERENCES words(id),study_id TEXT NOT NULL UNIQUE,
      package_id TEXT NOT NULL REFERENCES v2_content_packages(package_id),revision TEXT NOT NULL,
      FOREIGN KEY(word_id,study_id) REFERENCES v2_study_items(local_id,study_id))''',
    );
    _ensureAppImportStaging(db);
    db.execute('''CREATE TABLE IF NOT EXISTS v2_app_retired_words(
      word_id INTEGER PRIMARY KEY REFERENCES v2_app_word_refs(word_id),
      retired_generation INTEGER NOT NULL)''');
    db.execute(
      '''CREATE TABLE IF NOT EXISTS v2_app_updates(
      request_id TEXT PRIMARY KEY,book_id TEXT NOT NULL,package_id TEXT NOT NULL,
      expected_generation INTEGER NOT NULL,resulting_generation INTEGER NOT NULL,
      wordbook_id INTEGER NOT NULL,added INTEGER NOT NULL,reused INTEGER NOT NULL,
      retired INTEGER NOT NULL,reactivated INTEGER NOT NULL,conflicts INTEGER NOT NULL)''',
    );
    if (createReferenceView) db.execute(lexiconReferencePayloadViewSql);
    db.execute(_wordUpdateGuardSql);
    db.execute('''CREATE TRIGGER IF NOT EXISTS v2_app_guard_words_delete
      BEFORE DELETE ON words WHEN EXISTS(SELECT 1 FROM v2_app_word_refs WHERE word_id=OLD.id)
      BEGIN SELECT RAISE(ABORT,'v2 study identity must be retained'); END''');
    db.execute(
      '''CREATE TRIGGER IF NOT EXISTS v2_app_guard_fields_insert
      BEFORE INSERT ON word_fields WHEN EXISTS(SELECT 1 FROM v2_app_word_refs WHERE word_id=NEW.word_id)
      BEGIN SELECT RAISE(ABORT,'v2 details belong to canonical content'); END''',
    );
    if (db
        .select(
          "SELECT 1 FROM sqlite_master WHERE type='view' "
          "AND name='v2_wordbook_scope'",
        )
        .isNotEmpty) {
      // Existing collection readers see the new scope with the schema commit.
      db.execute(lexiconWordbookScopeViewSql);
    }
    db.execute('UPDATE v2_app_catalog_meta SET version=2 WHERE version=1');
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  }
}

void _omitUnusedSearchIndexes(Database db) {
  // Meaning and detail searches use leading wildcards and ordered scans.
  // Preserve any custom definition and the schema of established checkpoints.
  for (final column in [
    'search_meaning',
    'search_details',
    'search_details_compact',
  ]) {
    final name = 'idx_words_$column';
    final definition = 'CREATE INDEX $name ON words(wordbook_id, $column)';
    if (db.select('SELECT 1 FROM sqlite_schema WHERE name=? AND sql=?', [
      name,
      definition,
    ]).isNotEmpty) {
      db.execute('DROP INDEX $name');
    }
  }
}

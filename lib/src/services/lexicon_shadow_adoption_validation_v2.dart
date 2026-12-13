part of 'lexicon_shadow_preparation_v2.dart';

void _validateAdoptionManifest(String root, Map manifest) {
  if (manifest['format'] != 'lexicon.shadow-adoption.v3' ||
      manifest['rules'] != _adoptionRules ||
      manifest['directory'] != root ||
      manifest['switch_allowed'] != false ||
      manifest['redistribution_allowed'] != false) {
    throw StateError('Unsupported reference adoption manifest');
  }
}

Future<void> _verifyAdoptionFiles(String root, Map manifest, Map stage) async {
  for (final pair in [('input.sqlite', 'input'), ('stage.json', 'stage')]) {
    await _verifyShadowFileEvidence(
      await _regularShadowFile(p.join(root, pair.$1)),
      manifest[pair.$2] as Map,
    );
  }
  for (final pair in [
    ('identity.sqlite', 'identity'),
    ('identity_manifest.json', 'identity_manifest'),
  ]) {
    await _verifyShadowFileEvidence(
      await _regularShadowFile(p.join(root, pair.$1)),
      stage[pair.$2] as Map,
    );
  }
}

_AdoptionWriteScope? _checkAdoptionSnapshot(
  Database db,
  Database input,
  Database identity,
  Map manifest,
  Map stage,
  List<String> practiceSessions, {
  required bool reviewWriteScope,
}) {
  db.execute('BEGIN IMMEDIATE');
  try {
    _validateAdoptionDatabase(db, input, identity, manifest, stage);
    _verifyAdoptionPractice(db, manifest, practiceSessions);
    return reviewWriteScope ? _AdoptionWriteScope.review(db) : null;
  } finally {
    db.execute('ROLLBACK');
  }
}

void _validateAdoptionDatabase(
  Database db,
  Database input,
  Database identity,
  Map manifest,
  Map stage,
) {
  assertIsolatedApplicationConnection(db);
  final meta = db.select('SELECT * FROM v2_shadow_adoption_meta');
  if (_adoptionMediaFingerprint(db) != manifest['media_registry'] ||
      meta.length != 1 ||
      meta.single['id'] != 1 ||
      meta.single['rules'] != _adoptionRules ||
      jsonEncode(_contentSchema(db)) != jsonEncode(manifest['schema']) ||
      db.select('PRAGMA integrity_check').single.values.single != 'ok' ||
      db.select('PRAGMA foreign_key_check').isNotEmpty ||
      db.select('PRAGMA user_version').single.values.single !=
          input.select('PRAGMA user_version').single.values.single ||
      db.select('PRAGMA application_id').single.values.single !=
          input.select('PRAGMA application_id').single.values.single) {
    throw StateError('Reference adoption schema or integrity mismatch');
  }
  for (final version in [('v2_user_meta', 1), ('v2_app_catalog_meta', 2)]) {
    final rows = db.select('SELECT version FROM ${version.$1}');
    if (rows.length != 1 || rows.single['version'] != version.$2) {
      throw StateError('Reference adoption runtime version mismatch');
    }
  }
  const changed = {
    'words',
    'wordbooks',
    'word_fields',
    'word_field_styles',
    'word_field_tags',
    'word_field_media',
    'sqlite_sequence',
    'v2_content_meta',
    'v2_content_packages',
    'v2_active_content',
  };
  final unchanged = input
      .select("SELECT name FROM sqlite_master WHERE type='table' ORDER BY name")
      .map((r) => r['name'] as String)
      .where((n) => !changed.contains(n));
  if (jsonEncode(auditLexiconShadowTablesV2(db, unchanged)) !=
      jsonEncode(auditLexiconShadowTablesV2(input, unchanged))) {
    throw StateError(
      'Unrelated application data changed during reference adoption',
    );
  }
  _validateAdoptionInventory(db, input, identity, stage);
  _validateAdoptionWords(db, input, identity);
  final counts = _adoptionResult(manifest['directory'] as String, db);
  _validateAdoptionRuntimeInventory(db, input, manifest, counts);
}

void _validateAdoptionRuntimeInventory(
  Database db,
  Database input,
  Map manifest,
  LexiconShadowAdoptionV2 counts,
) {
  final progress = db
      .select(
        "SELECT coalesce(sum(processed),0) AS words,sum(CASE WHEN status='writing' THEN 1 ELSE 0 END) AS writing FROM v2_shadow_adoption_books",
      )
      .single;
  final processed = progress['words'] as int;
  final writing = (progress['writing'] ?? 0) as int;
  if ((counts.phase == 'prepared' &&
          (counts.adoptedBooks != 0 || writing != 0)) ||
      (counts.phase == 'references_ready' &&
          db
              .select(
                "SELECT 1 FROM v2_shadow_adoption_books WHERE status IN ('pending','writing') LIMIT 1",
              )
              .isNotEmpty)) {
    throw StateError('Reference adoption phase mismatch');
  }
  final registry = db.select('SELECT * FROM v2_content_meta');
  if (registry.length != 1 ||
      registry.single['version'] != 1 ||
      !p.equals(
        registry.single['root'] as String,
        p.join(manifest['directory'] as String, 'content'),
      )) {
    throw StateError('Reference adoption content root mismatch');
  }
  for (final table in [
    'v2_app_import_jobs',
    'v2_app_import_rows',
    'v2_app_retired_words',
    'v2_app_updates',
  ]) {
    if (db.select('SELECT 1 FROM $table LIMIT 1').isNotEmpty) {
      throw StateError('Unexpected post-adoption activity');
    }
  }
  for (final pair in [
    ('v2_study_items', processed),
    ('v2_overlays', processed),
    ('v2_app_word_refs', processed),
    ('v2_mutations', processed * 2),
    ('v2_content_packages', counts.adoptedBooks + writing),
    ('v2_active_content', counts.adoptedBooks),
    ('v2_app_books', counts.adoptedBooks),
  ]) {
    if (db.select('SELECT count(*) AS n FROM ${pair.$1}').single['n'] !=
        pair.$2) {
      throw StateError('Reference adoption relationship conservation failed');
    }
  }
  final oldSequence = input
      .select('SELECT * FROM sqlite_sequence ORDER BY name')
      .map((r) => r.values.toList())
      .toList();
  final preserved = db
      .select(
        "SELECT * FROM sqlite_sequence WHERE name!='v2_mutations' ORDER BY name",
      )
      .map((r) => r.values.toList())
      .toList();
  if (jsonEncode(oldSequence) != jsonEncode(preserved)) {
    throw StateError('Legacy sequence changed');
  }
  _requireAdoptionSequence(db, processed * 2);
}

void _requireAdoptionSequence(Database db, int expected) {
  final sequence = db.select(
    "SELECT seq FROM sqlite_sequence WHERE name='v2_mutations'",
  );
  if (expected == 0
      ? sequence.isNotEmpty
      : sequence.length != 1 || sequence.single['seq'] != expected) {
    throw StateError('Adoption mutation sequence mismatch');
  }
}

void _validateAdoptionInventory(
  Database db,
  Database input,
  Database identity,
  Map stage,
) {
  final books = identity.select('SELECT * FROM books ORDER BY old_book_id');
  if (db.select('SELECT count(*) AS n FROM wordbooks').single['n'] !=
          books.length ||
      db
              .select('SELECT count(*) AS n FROM v2_shadow_adoption_books')
              .single['n'] !=
          books.length) {
    throw StateError('Legacy book inventory mismatch');
  }
  for (final old in books) {
    final row = db.select(
      'SELECT * FROM v2_shadow_adoption_books WHERE old_book_id=?',
      [old['old_book_id']],
    ).single;
    final count =
        input.select('SELECT count(*) AS n FROM words WHERE wordbook_id=?', [
              old['old_book_id'],
            ]).single['n']
            as int;
    final reason = _adoptionBookReason(input, old, count, db);
    final package = (stage['packages'] as List)
        .cast<Map>()
        .where((r) => r['old_book_id'] == old['old_book_id'])
        .firstOrNull;
    if (row['book_id'] != old['book_id'] ||
        row['package_id'] != old['package_id'] ||
        row['expected'] != count ||
        row['gloss_language'] != package?['gloss_language'] ||
        row['reason'] != (reason ?? 'verified_content') ||
        (reason != null
            ? row['status'] != 'retained'
            : !{'pending', 'writing', 'adopted'}.contains(row['status'])) ||
        ({'pending', 'retained'}.contains(row['status']) &&
            row['processed'] != 0) ||
        (row['status'] == 'adopted' && row['processed'] != count)) {
      throw StateError('Reference adoption book disposition changed');
    }
    final actual = <String>[];
    archiveShadowLegacyBookV2(db, old['old_book_id'] as int, actual.add);
    final original = <String>[];
    archiveShadowLegacyBookV2(input, old['old_book_id'] as int, original.add);
    final adopted = row['status'] == 'adopted';
    if (adopted || row['status'] == 'writing') {
      final registered = db.select(
        'SELECT book_id FROM v2_content_packages WHERE package_id=?',
        [row['package_id']],
      );
      if (registered.length != 1 ||
          registered.single['book_id'] != row['book_id']) {
        throw StateError('Adoption retained package registration mismatch');
      }
    }
    _requireAdoptionStableCells(
      original,
      actual,
      adopted ? {'schema_version', 'word_count'} : {},
    );
    if (adopted) {
      final native = db.select(
        'SELECT schema_version,word_count FROM wordbooks WHERE id=?',
        [old['old_book_id']],
      ).single;
      final app = db.select('SELECT * FROM v2_app_books WHERE wordbook_id=?', [
        old['old_book_id'],
      ]).single;
      final active = db.select(
        'SELECT * FROM v2_active_content WHERE book_id=?',
        [old['book_id']],
      ).single;
      if (native['schema_version'] != 'pipeline.v2.0' ||
          native['word_count'] != count ||
          app['book_id'] != old['book_id'] ||
          app['package_id'] != old['package_id'] ||
          app['generation'] != 1 ||
          app['gloss_language'] != row['gloss_language'] ||
          active['package_id'] != old['package_id'] ||
          active['generation'] != 1) {
        throw StateError('Adopted book registry mismatch');
      }
    }
  }
}

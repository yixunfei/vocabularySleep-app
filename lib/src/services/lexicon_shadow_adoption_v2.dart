part of 'lexicon_shadow_preparation_v2.dart';

Future<LexiconShadowAdoptionV2> resumeLexiconShadowAdoptionV2(
  String directory, {
  int batchSize = 60,
  int batchByteLimit = _adoptionBatchByteLimit,
}) => Isolate.run(
  () => adoptLexiconShadowReferencesV2(
    directory,
    batchSize: batchSize,
    batchByteLimit: batchByteLimit,
  ),
);

/// Writes bounded word batches, then publishes a complete book. The artifact is
/// non-switchable until the remaining migration and rollback gates are met.
Future<LexiconShadowAdoptionV2> adoptLexiconShadowReferencesV2(
  String directory, {
  int batchSize = 60,
  int batchByteLimit = _adoptionBatchByteLimit,
  void Function(int wordId)? onWord,
  Future<void> Function(int wordbookId, int processed)? onBatch,
  Future<void> Function(int wordbookId)? onBook,
}) async {
  if (batchSize < 1 ||
      batchSize > 200 ||
      batchByteLimit < 64 * 1024 ||
      batchByteLimit > _adoptionBatchByteLimit) {
    throw ArgumentError('Adoption batch bounds: 1..200 words and 64KiB..64MiB');
  }
  final path = await _regularShadowFile(p.join(directory, 'adoption.json'));
  final root = p.dirname(path);
  final evidence = await _shadowFileEvidence(path);
  final manifest = await _contentReadJson(path);
  final stage = await _contentReadJson(p.join(root, 'stage.json'));
  _validateAdoptionManifest(root, manifest);
  final owner = PracticeWriterOwnership.acquire(
    await _regularShadowFile(p.join(root, 'application.sqlite')),
  );
  Database? db, input, identity;
  try {
    await _verifyAdoptionFiles(root, manifest, stage);
    input = sqlite3.open(p.join(root, 'input.sqlite'), mode: OpenMode.readOnly)
      ..execute('BEGIN');
    identity = sqlite3.open(
      p.join(root, 'identity.sqlite'),
      mode: OpenMode.readOnly,
    )..execute('BEGIN');
    _validateContentDatabase(input, identity, stage);
    final practiceSessions = _adoptionPracticeGate(input);
    db = sqlite3.open(p.join(root, 'application.sqlite'))
      ..execute('PRAGMA foreign_keys=ON');
    await _verifyAdoptionMediaFiles(db, root, manifest);
    await _verifyContentDependencies(root, {
      ...stage,
      'directory': root,
    }, identity);
    final writeScope = _checkAdoptionSnapshot(
      db,
      input,
      identity,
      manifest,
      stage,
      practiceSessions,
      reviewWriteScope: onWord == null,
    );
    await _runAdoptionBatches(
      db,
      input,
      identity,
      root,
      manifest,
      stage,
      batchSize,
      batchByteLimit,
      onWord,
      onBatch,
      onBook,
      writeScope,
    );
    await _verifyAdoptionFiles(root, manifest, stage);
    await _verifyShadowFileEvidence(path, evidence);
    await _verifyAdoptionMediaFiles(db, root, manifest);
    await _verifyContentDependencies(root, {
      ...stage,
      'directory': root,
    }, identity);
    db.execute('BEGIN IMMEDIATE');
    try {
      _validateAdoptionDatabase(db, input, identity, manifest, stage);
      _verifyAdoptionPractice(db, manifest, practiceSessions);
      if (db
          .select(
            "SELECT 1 FROM v2_shadow_adoption_books WHERE status IN ('pending','writing') LIMIT 1",
          )
          .isNotEmpty) {
        throw StateError('Incomplete reference adoption');
      }
      db.execute("UPDATE v2_shadow_adoption_meta SET phase='references_ready'");
      db.execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    }
    return _adoptionResult(root, db);
  } finally {
    db?.dispose();
    input?.dispose();
    identity?.dispose();
    owner.close();
  }
}

void _publishAdoptedBook(
  Database db,
  Row book,
  LexiconContentSelectionV2 selected,
) {
  final row = db.select(
    'SELECT status,processed FROM v2_shadow_adoption_books WHERE old_book_id=?',
    [book['old_book_id']],
  ).single;
  if (row['status'] != 'writing' || row['processed'] != book['expected']) {
    throw StateError('Cannot publish an incomplete adoption book');
  }
  db.execute('INSERT INTO v2_app_books VALUES(?,?,?,?,?)', [
    selected.bookId,
    book['old_book_id'],
    selected.packageId,
    book['gloss_language'],
    selected.generation,
  ]);
  db.execute(
    "UPDATE wordbooks SET schema_version='pipeline.v2.0',word_count=? WHERE id=?",
    [book['expected'], book['old_book_id']],
  );
  db.execute(
    "UPDATE v2_shadow_adoption_books SET status='adopted' WHERE old_book_id=?",
    [book['old_book_id']],
  );
}

LexiconStudyBindingV2 _adoptionBinding(Database identity, Row row) {
  final old = identity
      .select(
        '''SELECT w.*,b.book_id FROM words w JOIN books b
    ON b.old_book_id=w.old_book_id WHERE w.old_word_id=?''',
        [row['old_word_id']],
      )
      .single;
  return LexiconStudyBindingV2(
    old['old_word_id'] as int,
    old['study_id'] as String,
    old['book_id'] as String,
    old['item_id'] as String,
    old['entry_id'] as String,
    old['old_word_id'] as int,
  );
}

LexiconEntryV2 _adoptionBase(Row row) => LexiconEntryV2.fromJson(
  Map<String, Object?>.from(jsonDecode(row['base_json'] as String) as Map),
);
List<LexiconOverlayOp> _adoptionOps(Row row) =>
    (jsonDecode(row['ops_json'] as String) as List)
        .map(
          (op) =>
              LexiconOverlayOp.fromJson(Map<String, Object?>.from(op as Map)),
        )
        .toList();
String _adoptionOverlayPayload(Row row) => jsonEncode({
  'type': 'overlay.set',
  'study_id': row['study_id'],
  'base': jsonDecode(row['base_json'] as String),
  'ops': jsonDecode(row['ops_json'] as String),
  'expected_version': 0,
});

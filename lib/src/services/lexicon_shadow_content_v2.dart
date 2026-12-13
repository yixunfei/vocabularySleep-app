part of 'lexicon_shadow_preparation_v2.dart';

Future<LexiconShadowContentV2> resumeLexiconShadowContentV2(
  String directory, {
  int batchSize = 60,
}) => Isolate.run(
  () => stageLexiconShadowContentV2(directory, batchSize: batchSize),
);

/// Direct background entry; callbacks expose transaction boundaries for fault
/// injection. A thrown callback never makes an uncommitted row resumable.
Future<LexiconShadowContentV2> stageLexiconShadowContentV2(
  String directory, {
  int batchSize = 60,
  Future<void> Function(int oldWordId)? onRow,
  Future<void> Function(int processed)? onCheckpoint,
}) async {
  if (batchSize < 1 || batchSize > 200) {
    throw ArgumentError('Content batch size must be 1..200');
  }
  final jobFile = await _regularShadowFile(p.join(directory, 'job.json'));
  final jobEvidence = await _shadowFileEvidence(jobFile);
  final manifest = await _contentReadJson(jobFile);
  final root = p.dirname(jobFile);
  final application = await _regularShadowFile(
    p.join(root, 'application.sqlite'),
  );
  final owner = PracticeWriterOwnership.acquire(application);
  Database? db, identity;
  final reader = _ContentReader(root, manifest);
  try {
    _validateContentManifest(root, manifest);
    await _regularShadowFile(p.join(root, 'identity.sqlite'));
    await _verifyShadowFileEvidence(
      p.join(root, 'identity.sqlite'),
      manifest['identity'] as Map,
    );
    identity = sqlite3.open(
      p.join(root, 'identity.sqlite'),
      mode: OpenMode.readOnly,
    );
    identity.execute('BEGIN');
    // The ownership sidecar is held before SQLite recovers a possible hot journal.
    db = sqlite3.open(application);
    db.execute('PRAGMA foreign_keys=ON');
    await _verifyContentDependencies(root, manifest, identity);
    db.execute('BEGIN IMMEDIATE');
    try {
      _validateContentDatabase(db, identity, manifest);
    } finally {
      db.execute('ROLLBACK');
    }
    while (true) {
      final meta = db.select('SELECT * FROM v2_shadow_content_meta').single;
      if (meta['phase'] == 'content_staged') break;
      final rows = identity.select(
        '''SELECT w.*,b.package_id FROM words w
        JOIN books b ON b.old_book_id=w.old_book_id
        WHERE old_word_id>? ORDER BY old_word_id LIMIT ?''',
        [meta['cursor'], batchSize],
      );
      if (rows.isEmpty) break;
      await _stageContentBatch(db, identity, reader, rows, onRow);
      await onCheckpoint?.call(
        db
                .select('SELECT processed FROM v2_shadow_content_meta')
                .single['processed']
            as int,
      );
    }
    reader.close();
    await _verifyContentDependencies(root, manifest, identity);
    await _verifyShadowFileEvidence(jobFile, jobEvidence);
    db.execute('BEGIN IMMEDIATE');
    try {
      _validateContentDatabase(db, identity, manifest);
      final result = _contentResult(root, db, identity);
      if (result.processed != result.total) {
        throw StateError('Incomplete content staging');
      }
      db.execute("UPDATE v2_shadow_content_meta SET phase='content_staged'");
      db.execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    }
    return _contentResult(root, db, identity);
  } finally {
    reader.close();
    identity?.dispose();
    db?.dispose();
    owner.close();
  }
}

Future<void> _stageContentBatch(
  Database db,
  Database identity,
  _ContentReader reader,
  List<Row> rows,
  Future<void> Function(int)? onRow,
) async {
  db.execute('BEGIN IMMEDIATE');
  try {
    final meta = db.select('SELECT * FROM v2_shadow_content_meta').single;
    var chain = meta['chain_sha'] as String;
    var converted = meta['converted'] as int;
    var quarantined = meta['quarantined'] as int;
    var media = meta['media_count'] as int;
    for (final row in rows) {
      final values = await _convertContentRow(identity, reader, row);
      chain = _contentChain(chain, values);
      db.execute(
        'INSERT INTO v2_shadow_content_rows VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
        [...values, chain],
      );
      if (values[7] == 'converted') {
        converted++;
      } else {
        quarantined++;
      }
      media += values[13] as int;
      await onRow?.call(row['old_word_id'] as int);
    }
    db.execute(
      '''UPDATE v2_shadow_content_meta SET phase='staging',cursor=?,processed=?,
      converted=?,quarantined=?,media_count=?,chain_sha=? WHERE id=1''',
      [
        rows.last['old_word_id'],
        (meta['processed'] as int) + rows.length,
        converted,
        quarantined,
        media,
        chain,
      ],
    );
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  }
}

String _contentChain(String previous, List<Object?> values) =>
    sha256.convert(utf8.encode(jsonEncode([previous, ...values]))).toString();

class _ContentReader {
  _ContentReader(this.directory, this.manifest);
  final String directory;
  final Map manifest;
  int? _book;
  LexiconContentRepositoryV2? _repository;
  Map package(int book) => (manifest['packages'] as List)
      .cast<Map>()
      .singleWhere((r) => r['old_book_id'] == book);

  Future<LexiconEntryV2> entry(Row row) async {
    final book = row['old_book_id'] as int;
    if (_book != book) {
      close();
      _repository = await LexiconContentRepositoryV2.openPackage(
        _contentPackagePath(directory, package(book)),
      );
      _book = book;
    }
    final entry = _repository!.detail(
      row['entry_id'] as String,
      revision: row['revision'] as String,
    );
    if (entry == null ||
        lexiconContentRevisionV2(entry.data) != entry.revision) {
      throw StateError('Frozen content binding missing or damaged');
    }
    return entry;
  }

  void close() {
    _repository?.dispose();
    _repository = null;
    _book = null;
  }
}

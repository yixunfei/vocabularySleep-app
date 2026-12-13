part of 'lexicon_application_catalog_v2.dart';

Future<LexiconBookUpdateV2> _runBookUpdate(
  String path,
  String root,
  String source,
  int wordbookId,
  int expectedGeneration,
  String requestId,
  String? expectedPackageId,
) => Isolate.run(
  () => _stageBookUpdate(
    path,
    root,
    source,
    wordbookId,
    expectedGeneration,
    requestId,
    expectedPackageId,
  ),
  debugName: 'lexicon-book-update',
);

Future<LexiconBookUpdateV2> _stageBookUpdate(
  String path,
  String root,
  String source,
  int wordbookId,
  int expectedGeneration,
  String requestId,
  String? expectedPackageId,
) async {
  final db = sqlite3.open(path, mode: OpenMode.readWrite);
  LexiconContentRepositoryV2? content;
  try {
    assertIsolatedApplicationConnection(db);
    db.execute('PRAGMA foreign_keys=ON');
    db.execute('PRAGMA busy_timeout=5000');
    final books = db.select('SELECT * FROM v2_app_books WHERE wordbook_id=?', [
      wordbookId,
    ]);
    if (books.length != 1) throw StateError('Update requires installed book');
    final book = Map<String, Object?>.from(books.single);
    final installer = await LexiconPackageInstallerV2.open(db, root);
    final prepared = expectedPackageId == null
        ? await installer.prepare(source)
        : await installer.preparePublished(
            book['book_id'] as String,
            expectedPackageId,
            source,
          );
    if (book['book_id'] != prepared.bookId) {
      throw StateError('Update book identity mismatch');
    }
    LexiconBookUpdateV2? replay() => _readUpdateReceipt(
      db,
      prepared,
      wordbookId,
      expectedGeneration,
      requestId,
    );
    final prior = replay();
    if (prior != null) return prior;
    if (book['generation'] != expectedGeneration ||
        installer.active(prepared.bookId)?.generation != expectedGeneration) {
      final committed = replay();
      if (committed != null) return committed;
      throw StateError('Application update generation conflict');
    }
    content = await LexiconContentSelectionV2(
      bookId: prepared.bookId,
      packageId: prepared.packageId,
      generation: 0,
      directory: prepared.directory,
    ).open();
    // Only committed updates need a durable job record. Staging tables live on
    // this worker connection so an interrupted update cannot strand rows.
    db.execute('PRAGMA temp_store=FILE');
    _ensureAppImportStaging(db, connectionLocal: true);
    final jobId = const Uuid().v4();
    db.execute(
      'INSERT INTO v2_app_import_jobs'
      '(job_id,book_id,package_id,expected_items,status) VALUES (?,?,?,?,?)',
      [
        jobId,
        prepared.bookId,
        prepared.packageId,
        content.itemCount,
        'staging',
      ],
    );
    final clock = Stopwatch()..start();
    _stageContent(
      db,
      content,
      jobId,
      book['gloss_language'] as String,
      connectionLocal: true,
    );
    db.execute('UPDATE v2_app_import_jobs SET staging_ms=? WHERE job_id=?', [
      clock.elapsedMilliseconds,
      jobId,
    ]);
    return _activateBookUpdate(
      db,
      installer,
      prepared,
      content,
      jobId,
      book,
      expectedGeneration,
      requestId,
    );
  } finally {
    content?.dispose();
    db.dispose();
  }
}

LexiconBookUpdateV2 _activateBookUpdate(
  Database db,
  LexiconPackageInstallerV2 installer,
  LexiconPreparedPackageV2 prepared,
  LexiconContentRepositoryV2 content,
  String jobId,
  Map<String, Object?> book,
  int expectedGeneration,
  String requestId,
) {
  final wordbookId = book['wordbook_id'] as int;
  final clock = Stopwatch()..start();
  LexiconBookUpdateV2? replay() => _readUpdateReceipt(
    db,
    prepared,
    wordbookId,
    expectedGeneration,
    requestId,
  );
  LexiconBookUpdateV2? result;
  try {
    installer.activatePrepared(
      prepared,
      expectedGeneration: expectedGeneration,
      onActivate: (selection) {
        clock.reset();
        // The installer has acquired the write lock. Recheck all application
        // identity and use the latest overlays inside this same transaction.
        if (replay() != null) throw StateError('Concurrent update replay');
        final current = db.select(
          'SELECT * FROM v2_app_books WHERE wordbook_id=?',
          [wordbookId],
        ).single;
        if (current['generation'] != expectedGeneration ||
            current['package_id'] != book['package_id'] ||
            current['book_id'] != book['book_id'] ||
            current['gloss_language'] != book['gloss_language']) {
          throw StateError('Application changed during update preparation');
        }
        result = _commitBookUpdate(
          db,
          content,
          jobId,
          selection,
          wordbookId,
          book['gloss_language'] as String,
        );
        final r = result!;
        db.execute(
          'INSERT INTO v2_app_updates VALUES (?,?,?,?,?,?,?,?,?,?,?)',
          [
            requestId,
            selection.bookId,
            selection.packageId,
            expectedGeneration,
            selection.generation,
            wordbookId,
            r.added,
            r.reused,
            r.retired,
            r.reactivated,
            r.conflicts,
          ],
        );
        db.execute(
          'UPDATE v2_app_import_jobs SET adoption_ms=? WHERE job_id=?',
          [clock.elapsedMilliseconds, jobId],
        );
        db.execute(
          '''
          INSERT INTO main.v2_app_import_jobs
          (job_id,book_id,package_id,expected_items,staged_items,staging_ms,adoption_ms,status)
          SELECT job_id,book_id,package_id,expected_items,staged_items,staging_ms,adoption_ms,status
          FROM temp.v2_app_import_jobs WHERE job_id=?
        ''',
          [jobId],
        );
      },
    );
  } catch (_) {
    // A racing identical request may win between staging and activation.
    // Its durable receipt wins even if another later update is now active.
    final committed = replay();
    if (committed != null) return committed;
    rethrow;
  }
  return result!;
}

LexiconBookUpdateV2? _readUpdateReceipt(
  Database db,
  LexiconPreparedPackageV2 prepared,
  int wordbookId,
  int expectedGeneration,
  String requestId,
) {
  final rows = db.select('SELECT * FROM v2_app_updates WHERE request_id=?', [
    requestId,
  ]);
  if (rows.isEmpty) return null;
  final row = rows.single;
  if (row['book_id'] != prepared.bookId ||
      row['package_id'] != prepared.packageId ||
      row['wordbook_id'] != wordbookId ||
      row['expected_generation'] != expectedGeneration) {
    throw StateError('Update request identity changed');
  }
  return LexiconBookUpdateV2(
    wordbookId: wordbookId,
    packageId: prepared.packageId,
    generation: row['resulting_generation'] as int,
    added: row['added'] as int,
    reused: row['reused'] as int,
    retired: row['retired'] as int,
    reactivated: row['reactivated'] as int,
    conflicts: row['conflicts'] as int,
    alreadyApplied: true,
  );
}

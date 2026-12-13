part of 'lexicon_application_catalog_v2.dart';

const _applicationImportBatchSize = 60;

void _ensureAppImportStaging(Database db, {bool connectionLocal = false}) {
  final schema = connectionLocal ? 'temp.' : '';
  db.execute('''CREATE TABLE IF NOT EXISTS ${schema}v2_app_import_jobs(
      job_id TEXT PRIMARY KEY,book_id TEXT NOT NULL,package_id TEXT NOT NULL,
      expected_items INTEGER NOT NULL,staged_items INTEGER NOT NULL DEFAULT 0,
      staging_ms INTEGER,adoption_ms INTEGER,
      status TEXT NOT NULL CHECK(status IN ('staging','ready','complete')))''');
  db.execute('''CREATE TABLE IF NOT EXISTS ${schema}v2_app_import_rows(
      job_id TEXT NOT NULL REFERENCES v2_app_import_jobs(job_id),item_id TEXT NOT NULL,
      entry_id TEXT NOT NULL,revision TEXT NOT NULL,ordinal INTEGER NOT NULL,
      word TEXT NOT NULL,meaning TEXT NOT NULL,primary_gloss TEXT NOT NULL,
      search_word TEXT NOT NULL,search_meaning TEXT NOT NULL,search_details TEXT NOT NULL,
      search_word_compact TEXT NOT NULL,search_details_compact TEXT NOT NULL,
      PRIMARY KEY(job_id,item_id),UNIQUE(job_id,ordinal))''');
}

Future<int> _stageAndActivate(
  String path,
  String root,
  LexiconPreparedPackageV2 prepared,
  int expectedGeneration,
  String name,
  String glossLanguage,
) async {
  final db = sqlite3.open(path);
  LexiconContentRepositoryV2? content;
  try {
    assertIsolatedApplicationConnection(db);
    db.execute('PRAGMA foreign_keys=ON');
    db.execute('PRAGMA busy_timeout=5000');
    if (db.select('SELECT 1 FROM v2_app_books WHERE book_id=?', [
      prepared.bookId,
    ]).isNotEmpty) {
      throw StateError(
        'Existing application book requires version-update workflow',
      );
    }
    final installer = await LexiconPackageInstallerV2.open(db, root);
    content = await LexiconContentSelectionV2(
      bookId: prepared.bookId,
      packageId: prepared.packageId,
      generation: 0,
      directory: prepared.directory,
    ).open();
    final jobId = const Uuid().v4();
    db.execute(
      'INSERT INTO v2_app_import_jobs(job_id,book_id,package_id,expected_items,status) VALUES (?,?,?,?,?)',
      [
        jobId,
        prepared.bookId,
        prepared.packageId,
        content.itemCount,
        'staging',
      ],
    );
    final stageClock = Stopwatch()..start();
    _stageContent(db, content, jobId, glossLanguage);
    db.execute('UPDATE v2_app_import_jobs SET staging_ms=? WHERE job_id=?', [
      stageClock.elapsedMilliseconds,
      jobId,
    ]);
    var wordbookId = 0;
    installer.activatePrepared(
      prepared,
      expectedGeneration: expectedGeneration,
      onActivate: (selected) {
        final adoptClock = Stopwatch()..start();
        wordbookId = _adoptStagedBook(db, jobId, selected, name, glossLanguage);
        db.execute(
          'UPDATE v2_app_import_jobs SET adoption_ms=? WHERE job_id=?',
          [adoptClock.elapsedMilliseconds, jobId],
        );
      },
    );
    return wordbookId;
  } finally {
    content?.dispose();
    db.dispose();
  }
}

void _stageContent(
  Database db,
  LexiconContentRepositoryV2 content,
  String jobId,
  String glossLanguage, {
  bool connectionLocal = false,
}) {
  final begin = connectionLocal ? 'BEGIN' : 'BEGIN IMMEDIATE';
  var ordinal = 0;
  var staged = 0;
  final insert = db.prepare(
    'INSERT INTO v2_app_import_rows VALUES (${List.filled(13, '?').join(',')})',
  );
  try {
    while (true) {
      // Ordinary summaries share a bounded page; exceptionally large lemmas
      // fall back to one item. Full details are still decoded one at a time.
      final page = _stagingPage(content, ordinal);
      if (page.isEmpty) break;
      for (final item in page) {
        final entry = content.detail(item.entryId, revision: item.revision)!;
        final meanings = entry.glossesFor(glossLanguage);
        final display = WordEntry(
          wordbookId: 0,
          word: entry.lemma,
          meaning: meanings.join('\n'),
          primaryGloss: meanings.isEmpty ? '' : meanings.first,
          fields: LexiconWordProjectionV2.presentationFields(
            entry,
            glossLanguage,
            (_) => '',
            null,
          ),
        );
        final details = display.searchDetailsText;
        if (staged % _applicationImportBatchSize == 0) {
          db.execute(begin);
        }
        insert.execute([
          jobId,
          item.itemId,
          item.entryId,
          item.revision,
          item.ordinal,
          entry.lemma,
          display.displayMeaning,
          meanings.isEmpty ? '' : meanings.first,
          search_text.normalizeSearchText(entry.lemma),
          search_text.normalizeSearchText(display.searchMeaningText),
          search_text.normalizeSearchText(details),
          search_text.normalizeFuzzyCompactText(entry.lemma),
          search_text.normalizeFuzzyCompactText(details),
        ]);
        staged++;
        ordinal = item.ordinal;
        if (staged % _applicationImportBatchSize == 0) {
          db.execute(
            'UPDATE v2_app_import_jobs SET staged_items=? WHERE job_id=?',
            [staged, jobId],
          );
          db.execute('COMMIT');
        }
      }
    }
    if (db.autocommit) db.execute(begin);
    if (staged != content.itemCount) {
      throw StateError('Staged application item count mismatch');
    }
    db.execute(
      "UPDATE v2_app_import_jobs SET staged_items=?,status='ready' WHERE job_id=?",
      [staged, jobId],
    );
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  } finally {
    insert.dispose();
  }
}

List<LexiconItemSummaryV2> _stagingPage(
  LexiconContentRepositoryV2 content,
  int ordinal,
) {
  try {
    return content.page(
      afterOrdinal: ordinal,
      limit: _applicationImportBatchSize,
    );
  } on FormatException {
    // A single invalid item will fail again instead of being skipped.
    return content.page(afterOrdinal: ordinal, limit: 1);
  }
}

int _adoptStagedBook(
  Database db,
  String jobId,
  LexiconContentSelectionV2 selected,
  String name,
  String glossLanguage,
) {
  final job = db.select('SELECT * FROM v2_app_import_jobs WHERE job_id=?', [
    jobId,
  ]).single;
  if (job['status'] != 'ready' ||
      job['book_id'] != selected.bookId ||
      job['package_id'] != selected.packageId ||
      job['staged_items'] != job['expected_items']) {
    throw StateError('Application import not ready');
  }
  if (db.select('SELECT 1 FROM v2_app_books WHERE book_id=?', [
    selected.bookId,
  ]).isNotEmpty) {
    throw StateError('Application book was installed concurrently');
  }
  db.execute(
    'INSERT INTO wordbooks(name,path,word_count,schema_version,metadata_json) VALUES (?,?,?,?,?)',
    [
      name,
      'lexicon:v2:${selected.bookId}',
      job['staged_items'],
      'pipeline.v2.0',
      jsonEncode({'book_id': selected.bookId, 'gloss_language': glossLanguage}),
    ],
  );
  final bookId = db.lastInsertRowId;
  db.execute('INSERT INTO v2_app_books VALUES (?,?,?,?,?)', [
    selected.bookId,
    bookId,
    selected.packageId,
    glossLanguage,
    selected.generation,
  ]);
  final store = LexiconUserStoreV2(db);
  final projected = usesLexiconProjectedReferences(db);
  final read = db.prepare(
    'SELECT * FROM v2_app_import_rows WHERE job_id=? AND ordinal>? ORDER BY ordinal LIMIT 1',
  );
  final insert = db.prepare(
    '''INSERT INTO words(wordbook_id,word,meaning,primary_gloss,
    search_word,search_meaning,search_details,search_word_compact,search_details_compact,
    schema_version,sort_index) VALUES (?,?,?,?,?,?,?,?,?,?,?)''',
  );
  var ordinal = 0;
  var written = 0;
  try {
    while (true) {
      final rows = read.select([jobId, ordinal]);
      if (rows.isEmpty) break;
      final row = rows.single;
      insert.execute([
        bookId,
        for (final key in [
          'word',
          'meaning',
          'primary_gloss',
          'search_word',
          'search_meaning',
          'search_details',
          'search_word_compact',
          'search_details_compact',
        ])
          row[key],
        'pipeline.v2.0',
        row['ordinal'],
      ]);
      final wordId = db.lastInsertRowId;
      final binding = store.ensureStudyItem(
        bookId: selected.bookId,
        bookItemId: row['item_id'] as String,
        entryId: row['entry_id'] as String,
        localId: wordId,
      );
      db.execute(
        'UPDATE words SET entry_uid=?,source_payload_json=? WHERE id=?',
        [
          binding.studyId,
          projected
              ? null
              : encodeLexiconReferenceV2(
                  binding: binding,
                  packageId: selected.packageId,
                  revision: row['revision'] as String,
                  overlayRevision: null,
                  glossLanguage: glossLanguage,
                ),
          wordId,
        ],
      );
      db.execute('INSERT INTO v2_app_word_refs VALUES (?,?,?,?)', [
        wordId,
        binding.studyId,
        selected.packageId,
        row['revision'],
      ]);
      ordinal = row['ordinal'] as int;
      written++;
      if (written % _applicationImportBatchSize == 0) {
        // Reuse staged pages during adoption. A failed activation restores them.
        db.execute(
          'DELETE FROM v2_app_import_rows WHERE job_id=? AND ordinal<=?',
          [jobId, ordinal],
        );
      }
    }
    if (written != job['expected_items']) {
      throw StateError('Application adoption count mismatch');
    }
    db.execute(
      "UPDATE v2_app_import_jobs SET status='complete' WHERE job_id=?",
      [jobId],
    );
    db.execute('DELETE FROM v2_app_import_rows WHERE job_id=?', [jobId]);
    return bookId;
  } finally {
    read.dispose();
    insert.dispose();
  }
}

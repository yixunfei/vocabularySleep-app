part of 'lexicon_application_catalog_v2.dart';

LexiconBookUpdateV2 _commitBookUpdate(
  Database db,
  LexiconContentRepositoryV2 content,
  String jobId,
  LexiconContentSelectionV2 selected,
  int wordbookId,
  String glossLanguage,
) {
  final job = db.select('SELECT * FROM v2_app_import_jobs WHERE job_id=?', [
    jobId,
  ]).single;
  if (job['status'] != 'ready' ||
      job['book_id'] != selected.bookId ||
      job['package_id'] != selected.packageId ||
      job['staged_items'] != content.itemCount) {
    throw StateError('Application update not staged');
  }
  final store = LexiconUserStoreV2(db);
  final storeReference = !usesLexiconProjectedReferences(db);
  var added = 0, reused = 0, reactivated = 0, conflicts = 0, ordinal = 0;
  final read = db.prepare(
    'SELECT * FROM v2_app_import_rows WHERE job_id=? '
    'AND ordinal>? ORDER BY ordinal LIMIT 1',
  );
  // No async work in this scope. Rollback restores this guard on any failure.
  db.execute('DROP TRIGGER v2_app_guard_words_update');
  try {
    while (true) {
      final rows = read.select([jobId, ordinal]);
      if (rows.isEmpty) break;
      final row = rows.single;
      final (binding, isNew, wasRetired) = _updateStudyBinding(
        db,
        store,
        row,
        selected.bookId,
        wordbookId,
      );
      if (isNew) {
        added++;
      } else {
        reused++;
      }
      if (wasRetired) reactivated++;
      final upstream = content.detail(
        row['entry_id'] as String,
        revision: row['revision'] as String,
      );
      if (upstream == null) {
        throw StateError('Update canonical entry unavailable');
      }
      final view = store.resolve(binding.studyId, upstream);
      if (view.resolution.conflicts.isNotEmpty) conflicts++;
      ordinal = row['ordinal'] as int;
      final word = LexiconWordProjectionV2.fromView(
        view: view,
        binding: binding,
        wordbookId: wordbookId,
        ordinal: ordinal,
        glossLanguage: glossLanguage,
        packageId: selected.packageId,
        fieldLabel: (_) => '',
      ).word;
      _writeCanonicalSummary(db, word, storeReference: storeReference);
      db.execute(
        'INSERT INTO v2_app_word_refs VALUES (?,?,?,?) '
        'ON CONFLICT(word_id) DO UPDATE SET package_id=excluded.package_id,revision=excluded.revision',
        [binding.localId, binding.studyId, selected.packageId, row['revision']],
      );
      db.execute('DELETE FROM v2_app_retired_words WHERE word_id=?', [
        binding.localId,
      ]);
    }
    if (added + reused != content.itemCount) {
      throw StateError('Update count mismatch');
    }
    final retired = _retireMissingUpdateItems(db, selected, jobId);
    db.execute(
      'UPDATE v2_app_books SET package_id=?,generation=? WHERE wordbook_id=?',
      [selected.packageId, selected.generation, wordbookId],
    );
    db.execute('UPDATE wordbooks SET word_count=? WHERE id=?', [
      content.itemCount,
      wordbookId,
    ]);
    db.execute(_wordUpdateGuardSql);
    db.execute(
      "UPDATE v2_app_import_jobs SET status='complete' WHERE job_id=?",
      [jobId],
    );
    db.execute('DELETE FROM v2_app_import_rows WHERE job_id=?', [jobId]);
    return LexiconBookUpdateV2(
      wordbookId: wordbookId,
      packageId: selected.packageId,
      generation: selected.generation,
      added: added,
      reused: reused,
      retired: retired,
      reactivated: reactivated,
      conflicts: conflicts,
    );
  } finally {
    read.dispose();
  }
}

(LexiconStudyBindingV2, bool, bool) _updateStudyBinding(
  Database db,
  LexiconUserStoreV2 store,
  Map<String, Object?> row,
  String bookId,
  int wordbookId,
) {
  final old = db.select(
    'SELECT * FROM v2_study_items WHERE book_id=? AND book_item_id=?',
    [bookId, row['item_id']],
  );
  if (old.isNotEmpty) {
    final binding = LexiconStudyBindingV2.fromJson(old.single);
    if (binding.entryId != row['entry_id'] ||
        db.select(
              'SELECT 1 FROM words w JOIN v2_app_word_refs r ON r.word_id=w.id '
              'WHERE w.id=? AND w.wordbook_id=? AND w.entry_uid=? AND r.study_id=?',
              [binding.localId, wordbookId, binding.studyId, binding.studyId],
            ).length !=
            1) {
      throw StateError('Update study binding identity conflict');
    }
    final retired = db.select(
      'SELECT 1 FROM v2_app_retired_words WHERE word_id=?',
      [binding.localId],
    ).isNotEmpty;
    return (binding, false, retired);
  }
  db.execute(
    'INSERT INTO words(wordbook_id,word,meaning,primary_gloss,'
    'search_word,search_meaning,search_details,search_word_compact,search_details_compact,'
    'schema_version,sort_index) VALUES (?,?,?,?,?,?,?,?,?,?,?)',
    [
      wordbookId,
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
    ],
  );
  final wordId = db.lastInsertRowId;
  final binding = store.ensureStudyItem(
    bookId: bookId,
    bookItemId: row['item_id'] as String,
    entryId: row['entry_id'] as String,
    localId: wordId,
  );
  db.execute('UPDATE words SET entry_uid=? WHERE id=?', [
    binding.studyId,
    wordId,
  ]);
  return (binding, true, false);
}

int _retireMissingUpdateItems(
  Database db,
  LexiconContentSelectionV2 selected,
  String jobId,
) {
  db.execute(
    'INSERT INTO v2_app_retired_words '
    'SELECT r.word_id,? FROM v2_app_word_refs r '
    'JOIN v2_study_items s ON s.study_id=r.study_id '
    'WHERE s.book_id=? AND NOT EXISTS '
    '(SELECT 1 FROM v2_app_import_rows i WHERE i.job_id=? AND i.item_id=s.book_item_id) '
    'AND NOT EXISTS (SELECT 1 FROM v2_app_retired_words t WHERE t.word_id=r.word_id)',
    [selected.generation, selected.bookId, jobId],
  );
  return db.updatedRows;
}

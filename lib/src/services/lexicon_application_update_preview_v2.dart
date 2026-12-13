part of 'lexicon_application_catalog_v2.dart';

Future<LexiconBookUpdatePreviewV2> _runBookUpdatePreview(
  String path,
  String root,
  String source,
  int wordbookId,
  String? expectedPackageId,
) => Isolate.run(
  () => _previewBookUpdate(path, root, source, wordbookId, expectedPackageId),
);

Future<LexiconBookUpdatePreviewV2> _previewBookUpdate(
  String path,
  String root,
  String source,
  int wordbookId,
  String? expectedPackageId,
) async {
  final db = sqlite3.open(path, mode: OpenMode.readWrite);
  LexiconContentRepositoryV2? content;
  try {
    assertIsolatedApplicationConnection(db);
    db.execute('PRAGMA foreign_keys=ON');
    db.execute('PRAGMA busy_timeout=5000');
    final installer = await LexiconPackageInstallerV2.open(db, root);
    final prepared = await installer.prepare(
      source,
      expectedPackageId: expectedPackageId,
    );
    content = await LexiconContentSelectionV2(
      bookId: prepared.bookId,
      packageId: prepared.packageId,
      generation: 0,
      directory: prepared.directory,
    ).open();
    final store = LexiconUserStoreV2(db);
    // Temporary membership avoids a full book-sized Dart set and never stages
    // a user-state write. All statistics below use one application snapshot.
    db.execute('CREATE TEMP TABLE preview_items(item_id TEXT PRIMARY KEY)');
    db.execute('BEGIN');
    final books = db.select('SELECT * FROM v2_app_books WHERE wordbook_id=?', [
      wordbookId,
    ]);
    if (books.length != 1 || books.single['book_id'] != prepared.bookId) {
      throw StateError('Preview requires matching installed book');
    }
    if (expectedPackageId != null &&
        books.single['package_id'] == expectedPackageId) {
      throw StateError('Directory package already installed');
    }
    final generation = books.single['generation'] as int;
    if (installer.active(prepared.bookId)?.generation != generation) {
      throw StateError('Preview application generation mismatch');
    }
    final counts = _previewUpdateItems(db, content, store, wordbookId);
    final retired =
        db.select(
              'SELECT count(*) AS n FROM v2_study_items s '
              'JOIN v2_app_word_refs r ON r.study_id=s.study_id '
              'WHERE s.book_id=? AND NOT EXISTS '
              '(SELECT 1 FROM v2_app_retired_words t WHERE t.word_id=r.word_id) '
              'AND NOT EXISTS (SELECT 1 FROM preview_items p WHERE p.item_id=s.book_item_id)',
              [prepared.bookId],
            ).single['n']
            as int;
    db.execute('COMMIT');
    return LexiconBookUpdatePreviewV2(
      wordbookId: wordbookId,
      packageId: prepared.packageId,
      directory: prepared.directory,
      expectedGeneration: generation,
      added: counts.$1,
      reused: counts.$2,
      retired: retired,
      reactivated: counts.$3,
      changed: counts.$4,
      conflicts: counts.$5,
    );
  } finally {
    if (!db.autocommit) db.execute('ROLLBACK');
    content?.dispose();
    db.dispose();
  }
}

(int, int, int, int, int) _previewUpdateItems(
  Database db,
  LexiconContentRepositoryV2 content,
  LexiconUserStoreV2 store,
  int wordbookId,
) {
  var added = 0, reused = 0, reactivated = 0, changed = 0, conflicts = 0;
  var ordinal = 0;
  while (true) {
    final items = content.page(afterOrdinal: ordinal, limit: 60);
    if (items.isEmpty) break;
    for (final item in items) {
      db.execute('INSERT INTO preview_items VALUES (?)', [item.itemId]);
      final old = db.select(
        'SELECT s.*,r.revision,w.wordbook_id,w.entry_uid,r.word_id,r.study_id AS ref_study_id,'
        't.word_id AS retired_id FROM v2_study_items s '
        'LEFT JOIN v2_app_word_refs r ON r.study_id=s.study_id '
        'LEFT JOIN words w ON w.id=r.word_id '
        'LEFT JOIN v2_app_retired_words t ON t.word_id=r.word_id '
        'WHERE s.book_id=? AND s.book_item_id=?',
        [content.bookId, item.itemId],
      );
      if (old.isEmpty) {
        added++;
      } else {
        final row = old.single;
        if (row['entry_id'] != item.entryId ||
            row['wordbook_id'] != wordbookId ||
            row['word_id'] != row['local_id'] ||
            row['entry_uid'] != row['study_id']) {
          throw StateError('Preview study binding identity conflict');
        }
        reused++;
        if (row['retired_id'] != null) reactivated++;
        if (row['revision'] != item.revision) changed++;
        final upstream = content.detail(item.entryId, revision: item.revision);
        if (upstream == null) throw StateError('Preview missing content');
        final view = store.resolve(row['study_id'] as String, upstream);
        if (view.resolution.conflicts.isNotEmpty) conflicts++;
      }
      ordinal = item.ordinal;
    }
  }
  if (added + reused != content.itemCount) {
    throw StateError('Preview count mismatch');
  }
  return (added, reused, reactivated, changed, conflicts);
}

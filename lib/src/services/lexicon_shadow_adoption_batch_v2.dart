part of 'lexicon_shadow_preparation_v2.dart';

Future<void> _runAdoptionBatches(
  Database db,
  Database input,
  Database identity,
  String root,
  Map manifest,
  Map stage,
  int batchSize,
  int batchByteLimit,
  void Function(int)? onWord,
  Future<void> Function(int, int)? onBatch,
  Future<void> Function(int)? onBook,
  _AdoptionWriteScope? writeScope,
) async {
  final installer = await LexiconPackageInstallerV2.open(
    db,
    p.join(root, 'content'),
  );
  final store = LexiconUserStoreV2(db);
  for (final book in db.select(
    "SELECT * FROM v2_shadow_adoption_books WHERE status IN ('pending','writing') ORDER BY old_book_id",
  )) {
    final prepared = await installer.preparePublished(
      book['book_id'] as String,
      book['package_id'] as String,
      _contentPackagePath(root, book),
    );
    void validate() =>
        _validateAdoptionDatabase(db, input, identity, manifest, stage);
    _beginAdoptionBook(db, book, validate);
    await _ShadowAdoptionBatchWriter(
      db,
      input,
      identity,
      store,
      book,
      LexiconContentSelectionV2(
        bookId: prepared.bookId,
        packageId: prepared.packageId,
        generation: 0,
        directory: prepared.directory,
      ),
      validate,
      batchSize,
      batchByteLimit,
      onWord,
      onBatch,
      writeScope,
    ).run();
    installer.activatePrepared(
      prepared,
      expectedGeneration: 0,
      onActivate: (selected) {
        _publishAdoptedBook(db, book, selected);
        // Legacy triggers may write unrelated domains. Reject their effects
        // before committing this book, while SQLite can still roll it back.
        validate();
      },
    );
    await onBook?.call(book['old_book_id'] as int);
  }
}

const _adoptionBatchByteLimit = 64 * 1024 * 1024;

void _beginAdoptionBook(Database db, Row book, void Function() validate) {
  if (book['status'] == 'writing') return;
  db.execute('BEGIN IMMEDIATE');
  try {
    // The caller has just reverified this exact prepared package. Register it
    // for reference FKs without exposing an active book pointer.
    db.execute('INSERT INTO v2_content_packages VALUES(?,?)', [
      book['package_id'],
      book['book_id'],
    ]);
    db.execute(
      "UPDATE v2_shadow_adoption_books SET status='writing' WHERE old_book_id=? AND status='pending'",
      [book['old_book_id']],
    );
    if (db.updatedRows != 1) throw StateError('Adoption book state changed');
    db.execute("UPDATE v2_shadow_adoption_meta SET phase='adopting'");
    validate();
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  }
}

/// Streams one immutable input cursor. No batch of full entry objects is held.
class _ShadowAdoptionBatchWriter {
  _ShadowAdoptionBatchWriter(
    this.db,
    this.input,
    this.identity,
    this.store,
    this.book,
    this.selected,
    this.validate,
    this.batchSize,
    this.byteLimit,
    this.onWord,
    this.onBatch,
    this.writeScope,
  );
  final Database db, input, identity;
  final LexiconUserStoreV2 store;
  final Row book;
  final LexiconContentSelectionV2 selected;
  final void Function() validate;
  final int batchSize, byteLimit;
  final void Function(int)? onWord;
  final Future<void> Function(int bookId, int processed)? onBatch;
  final _AdoptionWriteScope? writeScope;

  Future<void> run() async {
    var processed =
        db.select(
              'SELECT processed FROM v2_shadow_adoption_books WHERE old_book_id=?',
              [book['old_book_id']],
            ).single['processed']
            as int;
    var mutationSequence = writeScope == null
        ? 0
        : db
                  .select(
                    'SELECT coalesce(sum(processed),0)*2 AS n FROM v2_shadow_adoption_books',
                  )
                  .single['n']
              as int;
    final read = input.prepare('''SELECT * FROM (
      SELECT c.*,row_number() OVER(ORDER BY w.sort_index,w.id) AS ordinal
      FROM v2_shadow_content_rows c JOIN words w ON w.id=c.old_word_id WHERE c.old_book_id=?
      ) WHERE ordinal>? ORDER BY ordinal''');
    try {
      final cursor = read.selectCursor([book['old_book_id'], processed]);
      var available = cursor.moveNext();
      while (available) {
        db.execute('BEGIN IMMEDIATE');
        try {
          writeScope?.requireCurrent();
          final checkpoint = db.select(
            'SELECT status,processed FROM v2_shadow_adoption_books WHERE old_book_id=?',
            [book['old_book_id']],
          ).single;
          if (checkpoint['status'] != 'writing' ||
              checkpoint['processed'] != processed) {
            throw StateError('Adoption checkpoint changed between batches');
          }
          var written = 0, bytes = 0;
          while (available && written < batchSize) {
            final row = cursor.current;
            final cost = _writeCost(row);
            if (cost > byteLimit) {
              throw StateError('Word exceeds adoption batch byte budget');
            }
            if (written > 0 && bytes + cost > byteLimit) break;
            _write(row);
            if (writeScope != null) {
              _verifyAdoptedWord(
                db,
                identity,
                store,
                row,
                book,
                mutationSequence + 1,
              );
              mutationSequence += 2;
            }
            bytes += cost;
            written++;
            processed = row['ordinal'] as int;
            available = cursor.moveNext();
          }
          db.execute(
            'UPDATE v2_shadow_adoption_books SET processed=? WHERE old_book_id=?',
            [processed, book['old_book_id']],
          );
          if (writeScope == null) {
            validate();
          } else {
            if (db.updatedRows != 1) {
              throw StateError('Adoption checkpoint disappeared');
            }
            _requireAdoptionSequence(db, mutationSequence);
            writeScope!.requireCurrent();
          }
          db.execute('COMMIT');
        } catch (_) {
          if (!db.autocommit) db.execute('ROLLBACK');
          rethrow;
        }
        await onBatch?.call(book['old_book_id'] as int, processed);
      }
      if (processed != book['expected']) {
        throw StateError('Adoption input prefix incomplete');
      }
    } finally {
      read.dispose();
    }
  }

  int _writeCost(Row row) {
    final rawBytes =
        identity.select(
              "SELECT coalesce(sum(length(CAST(payload AS BLOB))),0) AS n FROM raw_records WHERE kind='word' AND owner_id=?",
              [row['old_word_id']],
            ).single['n']
            as int;
    // Conservative encoded-work estimate for original cells, duplicated event/
    // overlay and derived summaries. This is not a physical journal size claim.
    return rawBytes +
        8 * utf8.encode(_adoptionOverlayPayload(row)).length +
        1024;
  }

  void _write(Row row) {
    final binding = _adoptionBinding(identity, row);
    adoptLexiconLegacyWordV2(
      db: db,
      store: store,
      binding: binding,
      base: _adoptionBase(row),
      operations: _adoptionOps(row),
      contentSha: row['content_sha'] as String,
      wordbookId: book['old_book_id'] as int,
      ordinal: row['ordinal'] as int,
      glossLanguage: book['gloss_language'] as String,
      selected: selected,
    );
    onWord?.call(binding.localId);
  }
}

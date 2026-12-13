part of 'database_service_native.dart';

void _refreshWordbookCountIn(Database db, int wordbookId) {
  final count = db.select(
    'SELECT COUNT(*) AS count FROM words WHERE ${wordbookReadScope(db, wordbookId)}',
    [wordbookId],
  ).single['count'];
  db.execute('UPDATE wordbooks SET word_count=? WHERE id=?', [
    count,
    wordbookId,
  ]);
}

/// Used by the collection import worker within its application transaction.
int applyLexiconCollectionImportMembersV2(
  Database db,
  int book, {
  required int? maxAdditions,
}) {
  const joins = '''
    FROM collection_import_members i
    LEFT JOIN v2_study_items s ON s.book_id=i.book_id AND s.book_item_id=i.item_id
    LEFT JOIN v2_app_word_refs r ON r.word_id=s.local_id AND r.study_id=s.study_id
    LEFT JOIN words w ON w.id=r.word_id AND w.entry_uid=s.study_id
    LEFT JOIN v2_app_books b ON b.book_id=s.book_id AND b.wordbook_id=w.wordbook_id
    LEFT JOIN v2_content_packages p ON p.book_id=i.book_id AND p.package_id=i.package_id
    LEFT JOIN v2_collection_members m ON m.collection_wordbook_id=?
      AND m.study_id=s.study_id
  ''';
  final conflict = db.select(
    '''
    SELECT i.book_id,i.item_id $joins
    WHERE b.book_id IS NULL OR p.book_id IS NULL OR s.entry_id<>i.entry_id
      OR r.package_id<>i.package_id OR r.revision<>i.revision
      OR (b.package_id<>i.package_id AND NOT EXISTS (
        SELECT 1 FROM v2_app_retired_words WHERE word_id=w.id))
      OR (m.word_id IS NOT NULL AND m.word_id<>s.local_id)
      OR EXISTS (SELECT 1 FROM v2_study_items reused
        WHERE reused.study_id=i.source_study AND reused.local_id<>s.local_id)
    LIMIT 1
  ''',
    [book],
  );
  if (conflict.isNotEmpty) {
    final row = conflict.single;
    throw LexiconCollectionImportException(
      LexiconCollectionImportProblem.member,
      '${row['book_id']} / ${row['item_id']}',
    );
  }
  final newMembers =
      db.select('SELECT count(*) AS n $joins WHERE m.study_id IS NULL', [
            book,
          ]).single['n']
          as int;
  if (maxAdditions == null) return newMembers;
  if (newMembers > maxAdditions) {
    throw const LexiconCollectionImportException(
      LexiconCollectionImportProblem.changed,
    );
  }
  db.execute(
    '''
    INSERT INTO v2_collection_members(collection_wordbook_id,study_id,word_id)
    SELECT ?,s.study_id,s.local_id $joins WHERE m.study_id IS NULL
  ''',
    [book, book],
  );
  final added = db.updatedRows;
  if (added != 0) _refreshWordbookCountIn(db, book);
  return added;
}

extension AppDatabaseServiceLexiconCollections on AppDatabaseService {
  /// Called only by the explicitly isolated v2 catalog, never default init.
  void initializeLexiconCollections() {
    assertIsolatedApplicationConnection(_db);
    if (_db
        .select(
          "SELECT 1 FROM sqlite_master WHERE type='table' AND name='lexicon_rollback_meta'",
        )
        .isNotEmpty) {
      throw StateError(
        'Legacy rollback cannot initialize canonical collections',
      );
    }
    _runInTransaction<void>(() {
      _db.execute('''
        CREATE TABLE IF NOT EXISTS v2_collection_meta(version INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS v2_collection_members(
          collection_wordbook_id INTEGER NOT NULL REFERENCES wordbooks(id),
          study_id TEXT NOT NULL,word_id INTEGER NOT NULL REFERENCES v2_app_word_refs(word_id),
          PRIMARY KEY(collection_wordbook_id,study_id),UNIQUE(collection_wordbook_id,word_id),
          FOREIGN KEY(word_id,study_id) REFERENCES v2_study_items(local_id,study_id));
        $lexiconWordbookScopeViewSql
        CREATE TRIGGER IF NOT EXISTS v2_collection_special_only
          BEFORE INSERT ON v2_collection_members WHEN NOT EXISTS(
            SELECT 1 FROM wordbooks WHERE id=NEW.collection_wordbook_id
            AND path IN ('builtin:task','builtin:favorites'))
          BEGIN SELECT RAISE(ABORT,'Reference membership requires special collection'); END;
        CREATE TRIGGER IF NOT EXISTS v2_collection_special_update_only
          BEFORE UPDATE OF collection_wordbook_id ON v2_collection_members WHEN NOT EXISTS(
            SELECT 1 FROM wordbooks WHERE id=NEW.collection_wordbook_id
            AND path IN ('builtin:task','builtin:favorites'))
          BEGIN SELECT RAISE(ABORT,'Reference membership requires special collection'); END;
      ''');
      final versions = _db.select('SELECT version FROM v2_collection_meta');
      if (versions.isEmpty) {
        _db.execute('INSERT INTO v2_collection_meta VALUES (1)');
      } else if (versions.length != 1 || versions.single['version'] != 1) {
        throw StateError('Unsupported reference collection version');
      }
    });
  }

  int? _lexiconCollectionSource(
    int book,
    String? uid, {
    bool requireKnown = false,
  }) {
    if (!usesReferencedWordbookScope(_db, book)) return null;
    final storage = wordbookReferenceStorage(_db)!;
    final rows = _db.select(
      'SELECT word_id FROM ${storage.identities} WHERE study_id=?',
      [uid],
    );
    if (rows.isEmpty) {
      if (requireKnown) {
        throw StateError('Missing reference collection study item');
      }
      return null;
    }
    if (_db.select('SELECT 1 FROM words WHERE wordbook_id=? AND entry_uid=?', [
      book,
      uid,
    ]).isNotEmpty) {
      throw StateError(
        'Existing copied lexical member requires explicit reconciliation',
      );
    }
    return rows.single['word_id'] as int;
  }

  bool? _tryAddLexiconCollection(
    int book,
    WordEntryPayload payload,
    bool refreshCount,
  ) {
    final wordId = _lexiconCollectionSource(
      book,
      payload.entryUid,
      requireKnown: payload.schemaVersion == 'pipeline.v2.0',
    );
    if (wordId == null) return null;
    return _runInTransaction<bool>(() {
      _db.execute(
        'INSERT INTO ${wordbookReferenceStorage(_db)!.members} VALUES (?,?,?) '
        'ON CONFLICT(collection_wordbook_id,study_id) DO NOTHING',
        [book, payload.entryUid, wordId],
      );
      final added = _db.updatedRows == 1;
      if (refreshCount) _refreshWordbookCount(book);
      return added;
    });
  }

  bool _tryRemoveLexiconCollection(int book, WordEntry entry) {
    final wordId = _lexiconCollectionSource(
      book,
      entry.entryUid,
      requireKnown: entry.schemaVersion == 'pipeline.v2.0',
    );
    if (wordId == null) return false;
    if (entry.id != null && entry.id != wordId) {
      throw StateError('Reference collection identity mismatch');
    }
    _runInTransaction<void>(() {
      _db.execute(
        'DELETE FROM ${wordbookReferenceStorage(_db)!.members} WHERE collection_wordbook_id=? AND study_id=?',
        [book, entry.entryUid],
      );
      _refreshWordbookCount(book);
    });
    return true;
  }

  void _clearLexiconCollection(int book) {
    if (!usesReferencedWordbookScope(_db, book)) return;
    _db.execute(
      'DELETE FROM ${wordbookReferenceStorage(_db)!.members} WHERE collection_wordbook_id=?',
      [book],
    );
  }

  void _requireNoLexiconCollectionExport(int book) {
    if (usesReferencedWordbookScope(_db, book) &&
        _db.select(
          'SELECT 1 FROM ${wordbookReferenceStorage(_db)!.members} WHERE collection_wordbook_id=? LIMIT 1',
          [book],
        ).isNotEmpty) {
      throw UnsupportedError('Reference collections require canonical export');
    }
  }
}

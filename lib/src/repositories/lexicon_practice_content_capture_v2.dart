part of 'lexicon_practice_content_store_v2.dart';

extension _PracticeContentCaptureV2 on LexiconPracticeContentStoreV2 {
  LexiconPracticeContentSnapshotV2 _capture(
    String id,
    int book,
    List<int> ids,
    PracticeContentScopeV2 scope,
  ) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      final replay = _captureReplay(id, book, ids, scope);
      if (replay != null) {
        _db.execute('COMMIT');
        return replay;
      }
      _db.execute(
        'INSERT INTO v2_practice_content_snapshots '
        '(snapshot_id,wordbook_id,item_count,created_at,scope_kind,capture_request_id) '
        'VALUES (?,?,?,?,?,?)',
        [
          id,
          book,
          ids.length,
          DateTime.now().toUtc().toIso8601String(),
          scope.name,
          id,
        ],
      );
      _captureItems(id, book, ids, scope);
      _db.execute('COMMIT');
      return LexiconPracticeContentSnapshotV2(
        id,
        book,
        ids.length,
        scope: scope,
      );
    } catch (_) {
      if (!_db.autocommit) _db.execute('ROLLBACK');
      rethrow;
    }
  }

  LexiconPracticeContentSnapshotV2? _captureReplay(
    String id,
    int book,
    List<int> ids,
    PracticeContentScopeV2 scope,
  ) {
    final rows = _db.select(
      'SELECT capture_request_id FROM v2_practice_content_snapshots WHERE snapshot_id=?',
      [id],
    );
    if (rows.isEmpty) return null;
    final prior = snapshot(id);
    if (rows.single['capture_request_id'] != id ||
        prior.wordbookId != book ||
        prior.length != ids.length ||
        prior.scope != scope) {
      throw StateError('Practice capture request identity changed');
    }
    // Compare every position, including duplicates, without loading the queue.
    final count = _db.select(
      'SELECT count(*) AS n FROM v2_practice_content_items WHERE snapshot_id=?',
      [id],
    ).single['n'];
    if (count != ids.length) {
      throw StateError('Incomplete practice capture replay');
    }
    for (var offset = 0; offset < ids.length; offset += 100) {
      final batch = ids.sublist(offset, (offset + 100).clamp(0, ids.length));
      final matches = _db.select(
        'SELECT count(*) AS n FROM json_each(?) j '
        'JOIN v2_practice_content_items i ON i.snapshot_id=? '
        'AND i.question_index=?+CAST(j.key AS INTEGER) AND i.word_id=j.value',
        [jsonEncode(batch), id, offset],
      ).single['n'];
      if (matches != batch.length) {
        throw StateError('Practice capture request queue changed');
      }
    }
    return prior;
  }

  void _captureItems(
    String id,
    int book,
    List<int> ids,
    PracticeContentScopeV2 scope,
  ) {
    final insert = _db.prepare(
      r'''
        INSERT INTO v2_practice_content_items
        SELECT ?1,?2+CAST(j.key AS INTEGER),r.word_id,r.study_id,
          r.package_id,r.revision,w.sort_index,b.gloss_language,
          COALESCE(o.version,0),o.revision,m.event_id
        FROM json_each(?3) j JOIN words w ON w.id=j.value
          __scope__
        JOIN v2_app_word_refs r ON r.word_id=w.id
        JOIN v2_study_items s ON s.study_id=r.study_id AND s.local_id=w.id
        JOIN v2_app_books b ON b.wordbook_id=w.wordbook_id
          AND b.book_id=s.book_id
        JOIN v2_content_packages p ON p.book_id=b.book_id AND p.package_id=r.package_id
        JOIN v2_active_content a ON a.book_id=b.book_id AND a.package_id=b.package_id
        LEFT JOIN v2_app_retired_words t ON t.word_id=r.word_id
        LEFT JOIN v2_overlays o ON o.study_id=r.study_id
        LEFT JOIN v2_mutations m ON json_extract(m.payload,'$.type')='overlay.set'
          AND json_extract(m.payload,'$.study_id')=o.study_id
          AND json_extract(m.payload,'$.expected_version')=o.version-1
        WHERE w.entry_uid=s.study_id AND (b.package_id=r.package_id OR t.word_id IS NOT NULL)
      '''
          .replaceAll(
            '__scope__',
            scope == PracticeContentScopeV2.wordbook
                ? 'AND w.id IN (SELECT id FROM words WHERE '
                      '${wordbookReadScope(_db, book).replaceAll("?", "?4")})'
                : '',
          ),
    );
    try {
      for (var offset = 0; offset < ids.length; offset += 100) {
        final end = (offset + 100).clamp(0, ids.length);
        final batch = ids.sublist(offset, end);
        insert.execute([
          id,
          offset,
          jsonEncode(batch),
          if (scope == PracticeContentScopeV2.wordbook) book,
        ]);
        if (_db.updatedRows != batch.length) {
          throw StateError('Missing or mismatched practice content identity');
        }
      }
    } finally {
      insert.dispose();
    }
  }
}

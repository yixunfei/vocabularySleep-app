part of 'native_practice_session_ledger.dart';

extension PracticePinnedOutcomeFork on NativePracticeSessionLedger {
  /// The same request repeats the committed clone even if the source advances.
  /// Copies only references, retaining package pins or frozen content hashes.
  LexiconPracticeContentSnapshotV2 forkPinnedOutcome(
    PracticePinnedRecoveryCheckpoint expected,
    PinnedPracticeSubset subset,
    String requestId,
  ) => _owned(() {
    if (requestId.trim().isEmpty || utf8.encode(requestId).length > 128) {
      throw ArgumentError('Invalid pinned fork request ID');
    }
    assertIsolatedApplicationConnection(db);
    final source = PracticePinnedContentSource.session(db, expected.sessionId);
    if (source.forkRequestExistsInOtherStore(requestId)) {
      throw StateError('Pinned fork request belongs to another content source');
    }
    final existing = db.select(
      'SELECT request_id,source_session_id,source_snapshot_id,source_cursor,subset,snapshot_id FROM ${source.forks} WHERE request_id=?',
      [requestId],
    );
    if (existing.isNotEmpty) {
      final row = existing.single;
      if (row['source_session_id'] != expected.sessionId ||
          row['source_snapshot_id'] != expected.contentSnapshot.id ||
          row['source_cursor'] != expected.cursor ||
          row['subset'] != subset.name) {
        throw StateError('Pinned fork request identity changed');
      }
      _outcomeCheckpoint(expected, replay: true);
      final meta = db.select(
        'SELECT wordbook_id,item_count,scope_kind FROM ${source.snapshots} WHERE snapshot_id=?',
        [row['snapshot_id']],
      ).single;
      return LexiconPracticeContentSnapshotV2(
        row['snapshot_id'] as String,
        meta['wordbook_id'] as int,
        meta['item_count'] as int,
        scope: PracticeContentScopeV2.values.byName(
          meta['scope_kind'] as String,
        ),
      );
    }
    final outcome = _preparePinnedOutcome(expected);
    final count = switch (subset) {
      PinnedPracticeSubset.all => outcome.checkpoint.contentSnapshot.length,
      PinnedPracticeSubset.remembered => outcome.rememberedCount,
      PinnedPracticeSubset.reinforce => outcome.reinforceCount,
    };
    if (count == 0) {
      throw StateError('No pinned content in the requested subset');
    }
    final selection = subset == PinnedPracticeSubset.all
        ? 'SELECT question_index,question_index AS next_index FROM ${source.itemTable} WHERE snapshot_id=?'
        : 'SELECT question_index,row_number() OVER(ORDER BY first_index)-1 AS next_index '
              'FROM temp.pinned_outcome_items WHERE ${_pinnedSubsetPredicate(subset)}';
    final snapshot = _cloneOutcomeSelection(
      source,
      expected,
      count,
      selection,
      [if (subset == PinnedPracticeSubset.all) expected.contentSnapshot.id],
    );
    db.execute(
      'INSERT INTO ${source.forks}(request_id,source_session_id,source_snapshot_id,source_cursor,subset,snapshot_id) VALUES (?,?,?,?,?,?)',
      [
        requestId,
        expected.sessionId,
        expected.contentSnapshot.id,
        expected.cursor,
        subset.name,
        snapshot.id,
      ],
    );
    return snapshot;
  });

  LexiconPracticeContentSnapshotV2 forkPinnedReading(
    PracticePinnedRecoveryCheckpoint expected,
    List<int> positions,
    String requestId,
  ) => _owned(() {
    if (!Uuid.isValidUUID(fromString: requestId) ||
        positions.isEmpty ||
        positions.length > 6 ||
        positions.toSet().length != positions.length ||
        positions.any(
          (position) => position < 0 || position >= expected.cursor,
        )) {
      throw ArgumentError('Invalid frozen reading selection');
    }
    assertIsolatedApplicationConnection(db);
    final source = PracticePinnedContentSource.session(db, expected.sessionId);
    const receipt = 'study_reading_practice_fork_v1';
    db.execute('''
      CREATE TABLE IF NOT EXISTS $receipt (
        request_id TEXT PRIMARY KEY, source_session_id TEXT NOT NULL,
        source_snapshot_id TEXT NOT NULL, positions TEXT NOT NULL, snapshot_id TEXT NOT NULL
      )
    ''');
    final prior = db.select('SELECT * FROM $receipt WHERE request_id=?', [
      requestId,
    ]);
    final encoded = jsonEncode(positions);
    if (prior.isNotEmpty) {
      final row = prior.single;
      if (row['source_session_id'] != expected.sessionId ||
          row['source_snapshot_id'] != expected.contentSnapshot.id ||
          row['positions'] != encoded) {
        throw StateError('Frozen reading selection changed');
      }
      _outcomeCheckpoint(expected, replay: true);
      return LexiconPracticeContentSnapshotV2(
        row['snapshot_id'] as String,
        expected.contentSnapshot.wordbookId,
        positions.length,
        scope: expected.contentSnapshot.scope,
      );
    }
    _preparePinnedOutcome(expected);
    final selection = [
      for (var index = 0; index < positions.length; index++)
        'SELECT ? AS question_index, $index AS next_index',
    ].join(' UNION ALL ');
    final snapshot = _cloneOutcomeSelection(
      source,
      expected,
      positions.length,
      selection,
      positions,
    );
    db.execute('INSERT INTO $receipt VALUES(?,?,?,?,?)', [
      requestId,
      expected.sessionId,
      expected.contentSnapshot.id,
      encoded,
      snapshot.id,
    ]);
    return snapshot;
  });

  PracticePinnedRecoveryCheckpoint launchPinnedReading(
    PracticePinnedRecoveryCheckpoint expected,
    List<int> positions,
    String title,
    String requestId,
  ) => _owned(() {
    final snapshot = forkPinnedReading(expected, positions, requestId);
    final context = PracticeRecoveryContext.pinned(
      sessionId: requestId,
      title: title,
      contentSnapshot: snapshot,
    );
    // The reader can close while the write completes. The practice page
    // activates the committed session when it opens.
    return launchPinnedPractice(
      context.definition,
      expected.view,
      null,
      startPaused: true,
    );
  });

  LexiconPracticeContentSnapshotV2 _cloneOutcomeSelection(
    PracticePinnedContentSource source,
    PracticePinnedRecoveryCheckpoint expected,
    int count,
    String selection,
    List<Object?> args,
  ) {
    final id = const Uuid().v4();
    db.execute(
      'INSERT INTO ${source.snapshots} '
      '(snapshot_id,wordbook_id,item_count,created_at,scope_kind) VALUES (?,?,?,?,?)',
      [
        id,
        expected.contentSnapshot.wordbookId,
        count,
        DateTime.now().toUtc().toIso8601String(),
        expected.contentSnapshot.scope.name,
      ],
    );
    final itemColumns = source.fresh
        ? 'content_sha256'
        : 'word_id,study_id,package_id,revision,ordinal,gloss_language,overlay_version,overlay_revision,overlay_event_id';
    final projected = itemColumns.split(',').map((c) => 'i.$c').join(',');
    db.execute(
      '''
      INSERT INTO ${source.itemTable}(snapshot_id,question_index,$itemColumns)
      SELECT ?,q.next_index,$projected
      FROM ($selection) q JOIN ${source.itemTable} i
        ON i.snapshot_id=? AND i.question_index=q.question_index
      ORDER BY q.next_index
    ''',
      [id, ...args, expected.contentSnapshot.id],
    );
    if (db.updatedRows != count) {
      throw StateError('Incomplete pinned subset clone');
    }
    if (!source.fresh &&
        db
            .select(
              "SELECT 1 FROM sqlite_master WHERE type='table' AND name='lexicon_rollback_practice_positions'",
            )
            .isNotEmpty) {
      db.execute(
        '''INSERT INTO lexicon_rollback_practice_positions
        SELECT ?,q.next_index,m.frozen_snapshot_id,m.frozen_question_index
        FROM ($selection) q JOIN lexicon_rollback_practice_positions m
          ON m.snapshot_id=? AND m.question_index=q.question_index ORDER BY q.next_index''',
        [id, ...args, expected.contentSnapshot.id],
      );
      if (db.updatedRows != count) {
        throw StateError('Incomplete frozen practice subset clone');
      }
    }
    return LexiconPracticeContentSnapshotV2(
      id,
      expected.contentSnapshot.wordbookId,
      count,
      scope: expected.contentSnapshot.scope,
    );
  }
}

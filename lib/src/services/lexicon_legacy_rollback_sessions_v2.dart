part of 'lexicon_legacy_rollback_v2.dart';

const _rollbackPracticeTables = {
  'lexicon_rollback_practice_bindings',
  'lexicon_rollback_practice_positions',
};

void _validateRollbackPracticeSessions(Database db) {
  _validateRollbackLegacyPractice(db);
  final sessions = _rollbackHasTable(db, 'practice_session_recovery')
      ? db.select(
          'SELECT session_id FROM practice_session_recovery WHERE format_version=3 ORDER BY rowid',
        )
      : <Row>[];
  if (_rollbackHasTable(db, 'v2_practice_session_content') &&
      db
              .select('SELECT count(*) n FROM v2_practice_session_content')
              .single['n'] !=
          sessions.length) {
    throw StateError('Pinned session binding inventory mismatch');
  }
  final reader = PracticePinnedReader(db);
  for (final row in sessions) {
    final id = row['session_id'] as String;
    final checkpoint = reader.readCheckpoint(id, validateQueue: true);
    for (var offset = 0; offset < checkpoint.cursor; offset += 60) {
      reader.readPinnedRecoveryAnswers(
        id,
        checkpoint.contentSnapshot.id,
        checkpoint.cursor,
        offset,
        60,
      );
    }
  }
  _validateRollbackPracticeLaunches(db, reader);
  _validateRollbackPracticeForks(db, reader);
  // User-defined objects on the rebuilt pin table cannot disappear silently.
  if (db
      .select(
        "SELECT 1 FROM sqlite_master WHERE tbl_name='v2_practice_content_items' AND type IN ('trigger','index') AND sql IS NOT NULL",
      )
      .isNotEmpty) {
    throw StateError('Unknown pinned content schema dependency');
  }
}

void _validateRollbackLegacyPractice(Database db) {
  if (!_rollbackHasTable(db, 'practice_session_recovery')) return;
  final sessions = db.select('''
    SELECT session_id FROM practice_session_recovery
    WHERE format_version=2 AND status IN ('active','paused') ORDER BY session_id
  ''');
  final reader = PracticeLegacyRecoveryReader(
    db,
    (_) => throw StateError(
      'Rollback requires an archived legacy practice session',
    ),
  );
  for (final session in sessions) {
    final id = session['session_id'] as String;
    if (PracticeLegacyAdoptionArchive.find(db, id) == null) {
      throw StateError('Unresolved session or import blocks rollback');
    }
    if (db
        .select(
          '''
      SELECT 1 FROM legacy_adoption_practice_words a
      LEFT JOIN words w ON w.id=a.word_id
      WHERE a.session_id=? AND w.id IS NULL LIMIT 1
    ''',
          [id],
        )
        .isNotEmpty) {
      throw StateError('Archived legacy practice word no longer exists');
    }
    reader.validate(id);
  }
}

void _validateRollbackPracticeLaunches(
  Database db,
  PracticePinnedReader reader,
) {
  if (!_rollbackHasTable(db, 'v2_practice_launches')) return;
  for (final row in db.select(
    'SELECT session_id,cursor_json FROM v2_practice_launches',
  )) {
    final context = reader
        .readCheckpoint(row['session_id'] as String, validateQueue: false)
        .context;
    final value = jsonDecode(row['cursor_json'] as String);
    if (context.rotationSource == null) {
      if (value != null ||
          context.rotationKey != null ||
          context.rotationSourceCount != null ||
          context.rotationBatchSize != null ||
          context.rotationCursorAdvance != null) {
        throw StateError('Unexpected pinned launch rotation');
      }
    } else if (value is! Map ||
        value.length != 2 ||
        value['expectedCursor'] is! int ||
        value['startIndex'] is! int ||
        (value['expectedCursor'] as int) < 0 ||
        (value['startIndex'] as int) < 0 ||
        (value['startIndex'] as int) >= (context.rotationSourceCount ?? 0) ||
        (context.rotationBatchSize ?? 0) < 1 ||
        (context.rotationKey?.trim().isEmpty ?? true) ||
        context.contentSnapshot!.length !=
            (context.rotationBatchSize ?? 0).clamp(
              1,
              context.rotationSourceCount ?? 1,
            )) {
      throw StateError('Invalid pinned launch rotation');
    }
  }
}

void _validateRollbackPracticeForks(Database db, PracticePinnedReader reader) {
  if (!_rollbackHasTable(db, 'v2_practice_content_forks')) return;
  for (final fork in db.select(
    'SELECT request_id,source_session_id,source_snapshot_id,source_cursor,subset,snapshot_id FROM v2_practice_content_forks ORDER BY rowid',
  )) {
    final cp = reader.readCheckpoint(
      fork['source_session_id'] as String,
      validateQueue: false,
    );
    final cursor = fork['source_cursor'] as int;
    if (cursor < 0 ||
        cursor > cp.cursor ||
        fork['source_snapshot_id'] != cp.contentSnapshot.id) {
      throw StateError('Invalid pinned fork source');
    }
    final latest = <String, ({int index, int quality, bool remembered})>{};
    for (var offset = 0; offset < cursor; offset += 60) {
      for (final answer in reader.readPinnedRecoveryAnswers(
        cp.sessionId,
        cp.contentSnapshot.id,
        cp.cursor,
        offset,
        (cursor - offset).clamp(1, 60),
      )) {
        final ref = answer.data['contentReference'] as Map;
        latest[ref['study_id'] as String] = (
          index: answer.index,
          quality: answer.quality,
          remembered: answer.remembered,
        );
      }
    }
    final positions = switch (fork['subset']) {
      'all' => List.generate(cp.contentSnapshot.length, (i) => i),
      'remembered' =>
        latest.values.where((a) => a.remembered).map((a) => a.index).toList(),
      'reinforce' =>
        latest.values
            .where((a) => [1, 3].contains(a.quality))
            .map((a) => a.index)
            .toList(),
      _ => throw StateError('Invalid pinned fork subset'),
    };
    final meta = db.select(
      'SELECT * FROM v2_practice_content_snapshots WHERE snapshot_id=?',
      [fork['snapshot_id']],
    ).single;
    if (positions.isEmpty ||
        meta['item_count'] != positions.length ||
        meta['wordbook_id'] != cp.contentSnapshot.wordbookId ||
        meta['scope_kind'] != cp.contentSnapshot.scope.name) {
      throw StateError('Pinned fork snapshot scope changed');
    }
    final columns = _practiceItemColumns.skip(2).join(',');
    for (var i = 0; i < positions.length; i++) {
      final source = db.select(
        'SELECT $columns FROM v2_practice_content_items WHERE snapshot_id=? AND question_index=?',
        [cp.contentSnapshot.id, positions[i]],
      ).single;
      final target = db.select(
        'SELECT $columns FROM v2_practice_content_items WHERE snapshot_id=? AND question_index=?',
        [fork['snapshot_id'], i],
      ).single;
      if (jsonEncode(source.values.toList()) !=
          jsonEncode(target.values.toList())) {
        throw StateError('Pinned fork content differs from its source');
      }
    }
  }
}

void _createRollbackPracticeRelations(Database source, Database target) {
  if (!_rollbackHasTable(source, 'v2_practice_content_snapshots')) return;
  target.execute('''
    CREATE TABLE lexicon_rollback_practice_bindings(
      local_id INTEGER PRIMARY KEY REFERENCES lexicon_rollback_study_items(word_id),
      study_id TEXT NOT NULL UNIQUE,book_id TEXT NOT NULL,book_item_id TEXT NOT NULL,
      entry_id TEXT NOT NULL,legacy_word_id INTEGER,UNIQUE(local_id,study_id));
    CREATE TABLE v2_practice_content_items(
      snapshot_id TEXT NOT NULL REFERENCES v2_practice_content_snapshots(snapshot_id),
      question_index INTEGER NOT NULL CHECK(question_index>=0),
      word_id INTEGER NOT NULL,study_id TEXT NOT NULL,package_id TEXT NOT NULL,
      revision TEXT NOT NULL,ordinal INTEGER NOT NULL CHECK(ordinal>0),gloss_language TEXT NOT NULL,
      overlay_version INTEGER NOT NULL CHECK(overlay_version>=0),overlay_revision TEXT,overlay_event_id TEXT,
      PRIMARY KEY(snapshot_id,question_index),
      FOREIGN KEY(word_id,study_id) REFERENCES lexicon_rollback_practice_bindings(local_id,study_id),
      CHECK((overlay_version=0 AND overlay_revision IS NULL AND overlay_event_id IS NULL)
        OR (overlay_version>0 AND overlay_revision IS NOT NULL AND overlay_event_id IS NOT NULL)));
    CREATE TABLE lexicon_rollback_practice_positions(
      snapshot_id TEXT NOT NULL,question_index INTEGER NOT NULL,
      frozen_snapshot_id TEXT NOT NULL,frozen_question_index INTEGER NOT NULL,
      PRIMARY KEY(snapshot_id,question_index),
      FOREIGN KEY(snapshot_id,question_index) REFERENCES v2_practice_content_items(snapshot_id,question_index));
  ''');
  for (final row in source.select(
    'SELECT local_id,study_id,book_id,book_item_id,entry_id,legacy_word_id FROM v2_study_items ORDER BY local_id',
  )) {
    target.execute(
      'INSERT INTO lexicon_rollback_practice_bindings VALUES(?,?,?,?,?,?)',
      row.values.toList(),
    );
  }
  for (final row in source.select(
    'SELECT rowid,* FROM v2_practice_content_items ORDER BY rowid',
  )) {
    target.execute(
      'INSERT INTO v2_practice_content_items(rowid,${_practiceItemColumns.join(',')}) VALUES(${List.filled(12, '?').join(',')})',
      row.values.toList(),
    );
    target.execute(
      'INSERT INTO lexicon_rollback_practice_positions VALUES(?,?,?,?)',
      [
        row['snapshot_id'],
        row['question_index'],
        row['snapshot_id'],
        row['question_index'],
      ],
    );
  }
}

void _verifyRollbackPracticeRelations(Database source, Database target) {
  if (_rollbackHasTable(source, 'practice_task_outbox')) {
    PracticeTaskOutboxReader(target).validateAll();
  }
  final before = auditLexiconApplicationStateV2(source)['tables'] as Map;
  final after = auditLexiconApplicationStateV2(target)['tables'] as Map;
  for (final name in const [
    'v2_practice_content_meta',
    'v2_practice_content_snapshots',
    'v2_practice_session_content',
    'v2_practice_content_forks',
    'v2_practice_launches',
    'practice_sessions',
    'practice_session_queue',
    'practice_session_recovery',
    'practice_answer_receipts',
    'practice_task_outbox',
    ...adoptedLegacyPracticeTables,
  ]) {
    if (jsonEncode(before[name]) != jsonEncode(after[name])) {
      throw StateError('Rollback changed preserved practice history: $name');
    }
  }
  if (!_rollbackHasTable(source, 'v2_practice_content_snapshots')) {
    _validateRollbackLegacyPractice(target);
    return;
  }
  for (final pair in [
    (
      'SELECT rowid,* FROM v2_practice_content_items ORDER BY rowid',
      'SELECT rowid,* FROM v2_practice_content_items ORDER BY rowid',
    ),
    (
      'SELECT local_id,study_id,book_id,book_item_id,entry_id,legacy_word_id FROM v2_study_items ORDER BY local_id',
      'SELECT local_id,study_id,book_id,book_item_id,entry_id,legacy_word_id FROM lexicon_rollback_practice_bindings ORDER BY local_id',
    ),
    (
      'SELECT snapshot_id,question_index,snapshot_id AS frozen_snapshot_id,question_index AS frozen_question_index FROM v2_practice_content_items ORDER BY snapshot_id,question_index',
      'SELECT snapshot_id,question_index,frozen_snapshot_id,frozen_question_index FROM lexicon_rollback_practice_positions ORDER BY snapshot_id,question_index',
    ),
  ]) {
    if (jsonEncode(
          source.select(pair.$1).map((r) => r.values.toList()).toList(),
        ) !=
        jsonEncode(
          target.select(pair.$2).map((r) => r.values.toList()).toList(),
        )) {
      throw StateError('Rollback pinned practice relationship changed');
    }
  }
  _validateRollbackPracticeSessions(target);
}

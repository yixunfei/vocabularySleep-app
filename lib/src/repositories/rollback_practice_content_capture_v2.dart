part of 'rollback_practice_content_store_v2.dart';

const _captureColumns = {
  'lexicon_rollback_capture_meta': ['version'],
  'lexicon_rollback_capture_snapshots': [
    'snapshot_id',
    'wordbook_id',
    'item_count',
    'scope_kind',
    'created_at',
  ],
  'lexicon_rollback_capture_contents': [
    'content_sha256',
    'word_id',
    'wordbook_id',
    'entry_uid',
    'word_json',
  ],
  'lexicon_rollback_capture_items': [
    'snapshot_id',
    'question_index',
    'content_sha256',
  ],
};

void _prepareRollbackCaptureSchema(Database db) {
  final triggers = db.select(
    "SELECT tbl_name FROM sqlite_master WHERE type='trigger'",
  );
  if (triggers.any(
    (row) =>
        _captureColumns.containsKey(row['tbl_name']) ||
        _captureSessionColumns.containsKey(row['tbl_name']),
  )) {
    throw StateError('Unknown trigger on owned rollback capture storage');
  }
  final existing = db
      .select("SELECT name FROM sqlite_master WHERE type='table'")
      .map((r) => r['name'])
      .where(_captureColumns.containsKey)
      .toSet();
  if (existing.isNotEmpty && existing.length != _captureColumns.length) {
    throw StateError('Partial rollback capture schema');
  }
  if (existing.isEmpty) {
    db.execute('''
      CREATE TABLE lexicon_rollback_capture_meta(version INTEGER NOT NULL CHECK(version=1));
      INSERT INTO lexicon_rollback_capture_meta VALUES(1);
      CREATE TABLE lexicon_rollback_capture_snapshots(
        snapshot_id TEXT PRIMARY KEY,wordbook_id INTEGER NOT NULL,
        item_count INTEGER NOT NULL CHECK(item_count BETWEEN 1 AND 50000),
        scope_kind TEXT NOT NULL CHECK(scope_kind IN ('wordbook','explicitQueue')),
        created_at TEXT NOT NULL);
      CREATE TABLE lexicon_rollback_capture_contents(
        content_sha256 TEXT PRIMARY KEY,word_id INTEGER NOT NULL,
        wordbook_id INTEGER NOT NULL,entry_uid TEXT,word_json TEXT NOT NULL);
      CREATE TABLE lexicon_rollback_capture_items(
        snapshot_id TEXT NOT NULL REFERENCES lexicon_rollback_capture_snapshots(snapshot_id),
        question_index INTEGER NOT NULL CHECK(question_index>=0),
        content_sha256 TEXT NOT NULL REFERENCES lexicon_rollback_capture_contents(content_sha256),
        PRIMARY KEY(snapshot_id,question_index));
    ''');
  }
  for (final entry in _captureColumns.entries) {
    final columns = db
        .select('PRAGMA table_xinfo(${entry.key})')
        .map((r) => r['name'])
        .toList();
    if (jsonEncode(columns) != jsonEncode(entry.value)) {
      throw StateError('Unknown rollback capture schema: ${entry.key}');
    }
  }
  _prepareRollbackCaptureSessions(db);
}

extension _RollbackPracticeCaptureV2 on RollbackPracticeContentStoreV2 {
  void _capture(
    String path,
    LexiconPracticeContentSnapshotV2 meta,
    List<int> ids,
  ) {
    if (_replay(meta, ids)) return;
    if (db.select('SELECT 1 FROM wordbooks WHERE id=?', [
      meta.wordbookId,
    ]).isEmpty) {
      throw StateError('Missing capture launch book');
    }
    final historical = db.select(
      "SELECT 1 FROM sqlite_master WHERE type='table' AND name='v2_practice_content_snapshots'",
    );
    if (historical.isNotEmpty &&
        db.select(
          'SELECT 1 FROM v2_practice_content_snapshots WHERE snapshot_id=?',
          [meta.id],
        ).isNotEmpty) {
      throw StateError('Capture ID already belongs to historical content');
    }
    db.execute(
      'INSERT INTO lexicon_rollback_capture_snapshots VALUES(?,?,?,?,?)',
      [
        meta.id,
        meta.wordbookId,
        meta.length,
        meta.scope.name,
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
    db.execute('INSERT INTO lexicon_rollback_capture_requests VALUES(?,?)', [
      meta.id,
      meta.id,
    ]);
    // Cache only hashes in SQLite; repeated positions do not rehydrate large DTOs.
    db.execute(
      'CREATE TEMP TABLE captured_rollback_words(word_id INTEGER PRIMARY KEY,content_sha256 TEXT NOT NULL)',
    );
    final application = AppDatabaseService.forPracticeWriter(db, path);
    final lookup = db.prepare(
      'SELECT content_sha256 FROM temp.captured_rollback_words WHERE word_id=?',
    );
    final cache = db.prepare(
      'INSERT INTO temp.captured_rollback_words VALUES(?,?)',
    );
    final insert = db.prepare(
      'INSERT INTO lexicon_rollback_capture_items VALUES(?,?,?)',
    );
    try {
      for (var index = 0; index < ids.length; index++) {
        final id = ids[index];
        final cached = lookup.select([id]);
        final hash = cached.isEmpty
            ? _captureWord(application, meta, id)
            : cached.single['content_sha256'] as String;
        if (cached.isEmpty) cache.execute([id, hash]);
        insert.execute([meta.id, index, hash]);
      }
    } finally {
      lookup.dispose();
      cache.dispose();
      insert.dispose();
    }
    if (!_replay(meta, ids)) throw StateError('Incomplete rollback capture');
  }

  String _captureWord(
    AppDatabaseService app,
    LexiconPracticeContentSnapshotV2 meta,
    int id,
  ) {
    final scope = meta.scope == PracticeContentScopeV2.wordbook
        ? 'AND (${wordbookReadScope(db, meta.wordbookId)})'
        : '';
    if (db.select(
      'SELECT 1 FROM words WHERE id=? $scope AND EXISTS(SELECT 1 FROM wordbooks b WHERE b.id=words.wordbook_id)',
      [id, if (meta.scope == PracticeContentScopeV2.wordbook) meta.wordbookId],
    ).isEmpty) {
      throw StateError('Missing word or word outside capture scope');
    }
    _checkWordSize(id);
    final word = app.getFullWordsByIds([id])[id];
    if (word == null) throw StateError('Missing rollback word');
    final payload = jsonEncode(word.toJsonMap());
    if (utf8.encode(payload).length >
        RollbackPracticeContentStoreV2.maxContentBytes) {
      throw const FormatException('Oversized rollback word');
    }
    final hash = sha256.convert(utf8.encode(payload)).toString();
    final expected = <String, Object?>{
      'content_sha256': hash,
      'word_id': word.id,
      'wordbook_id': word.wordbookId,
      'entry_uid': word.entryUid,
      'word_json': payload,
    };
    _decode(expected);
    db.execute(
      'INSERT INTO lexicon_rollback_capture_contents VALUES(?,?,?,?,?) ON CONFLICT(content_sha256) DO NOTHING',
      expected.values.toList(),
    );
    final saved = db.select(
      'SELECT * FROM lexicon_rollback_capture_contents WHERE content_sha256=?',
      [hash],
    ).single;
    if (jsonEncode(saved.values.toList()) !=
        jsonEncode(expected.values.toList())) {
      throw StateError('Conflicting rollback content identity');
    }
    return hash;
  }

  bool _replay(LexiconPracticeContentSnapshotV2 meta, List<int> ids) {
    if (db.select(
      'SELECT 1 FROM lexicon_rollback_capture_snapshots WHERE snapshot_id=?',
      [meta.id],
    ).isEmpty) {
      return false;
    }
    if (db.select(
          'SELECT 1 FROM lexicon_rollback_capture_requests WHERE snapshot_id=? AND request_id=?',
          [meta.id, meta.id],
        ).length !=
        1) {
      throw StateError('Snapshot was not created by this capture request');
    }
    if (jsonEncode(snapshot(meta.id).toJson()) != jsonEncode(meta.toJson()) ||
        db.select(
              'SELECT count(*) n FROM lexicon_rollback_capture_items WHERE snapshot_id=?',
              [meta.id],
            ).single['n'] !=
            ids.length) {
      throw StateError('Rollback capture request identity changed');
    }
    for (var offset = 0; offset < ids.length; offset += 100) {
      final batch = ids.sublist(offset, (offset + 100).clamp(0, ids.length));
      final count = db
          .select(
            '''SELECT count(*) n FROM json_each(?) j
        CROSS JOIN lexicon_rollback_capture_items i ON i.snapshot_id=? AND i.question_index=?+CAST(j.key AS INTEGER)
        CROSS JOIN lexicon_rollback_capture_contents c ON c.content_sha256=i.content_sha256 WHERE c.word_id=j.value''',
            [jsonEncode(batch), meta.id, offset],
          )
          .single['n'];
      if (count != batch.length) {
        throw StateError('Rollback capture request queue changed');
      }
    }
    final statement = db.prepare(
      '''SELECT content_sha256,word_id,wordbook_id,entry_uid,
      CASE WHEN length(CAST(word_json AS BLOB))<=? THEN word_json END AS word_json
      FROM lexicon_rollback_capture_contents WHERE content_sha256 IN
      (SELECT content_sha256 FROM lexicon_rollback_capture_items WHERE snapshot_id=?)''',
    );
    try {
      final cursor = statement.selectCursor([
        RollbackPracticeContentStoreV2.maxContentBytes,
        meta.id,
      ]);
      while (cursor.moveNext()) {
        if (cursor.current['word_json'] is! String) {
          throw const FormatException('Oversized rollback word');
        }
        _decode(cursor.current);
      }
    } finally {
      statement.dispose();
    }
    return true;
  }

  void _checkWordSize(int id) {
    var bytes = 0;
    for (final query in const [
      (
        'words',
        'id=?',
        [
          'word',
          'entry_uid',
          'meaning',
          'primary_gloss',
          'search_word',
          'search_meaning',
          'search_details',
          'search_word_compact',
          'search_details_compact',
          'schema_version',
          'source_payload_json',
          'extension_json',
          'entry_json',
        ],
      ),
      (
        'word_fields',
        'word_id=?',
        ['field_key', 'field_label', 'field_value_json', 'style_json'],
      ),
      (
        'word_field_tags',
        'word_field_id IN (SELECT id FROM word_fields WHERE word_id=?)',
        ['tag'],
      ),
      (
        'word_field_media',
        'word_field_id IN (SELECT id FROM word_fields WHERE word_id=?)',
        ['media_type', 'media_source', 'media_label', 'mime_type'],
      ),
      (
        'word_field_styles',
        'word_field_id IN (SELECT id FROM word_fields WHERE word_id=?)',
        ['background_hex', 'border_hex', 'text_hex', 'accent_hex'],
      ),
    ]) {
      final sum = query.$3
          .map((name) => 'coalesce(length(CAST($name AS BLOB)),0)')
          .join('+');
      bytes +=
          db.select(
                'SELECT coalesce(sum(256+$sum),0) n FROM ${query.$1} WHERE ${query.$2}',
                [id],
              ).single['n']
              as int;
      if (bytes > RollbackPracticeContentStoreV2.maxContentBytes) {
        throw const FormatException('Oversized rollback source');
      }
    }
  }
}

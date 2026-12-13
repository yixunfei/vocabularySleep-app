part of 'reading_library_store.dart';

typedef ReadingDraftRevision = ({String id, int revision});
typedef StoredReadingDraft = ({ReadingDraftRevision version, String payload});
typedef ReadingDraftListItem = ({
  ReadingDraftRevision version,
  String? title,
  String? sourceName,
  List<String> words,
  int targetCount,
});

class ReadingDraftConflict implements Exception {
  const ReadingDraftConflict();
}

class _ReadingDraftStorage {
  _ReadingDraftStorage(this._db);

  final Database _db;
  static const _table = ReadingLibraryStore.draftTable;
  static const _legacy = 'study_reading_draft_legacy';

  /// Called inside the reading schema savepoint. Copy the legacy payload
  /// byte for byte, even when its contents cannot be opened by this version.
  static void createSchema(Database db) {
    final legacy = db
        .select('PRAGMA table_info($_table)')
        .any((row) => row['name'] == 'singleton');
    if (legacy) db.execute('ALTER TABLE $_table RENAME TO $_legacy');
    db.execute('''
      CREATE TABLE IF NOT EXISTS $_table (
        id TEXT PRIMARY KEY NOT NULL,
        revision INTEGER NOT NULL CHECK(revision >= 1),
        edit_order INTEGER NOT NULL CHECK(edit_order >= 1),
        payload TEXT NOT NULL
      );
      CREATE INDEX IF NOT EXISTS study_reading_draft_order
        ON $_table(edit_order DESC, id);
    ''');
    if (legacy) {
      db.execute(
        'INSERT INTO $_table SELECT ?,1,1,payload FROM $_legacy WHERE singleton=1',
        [const Uuid().v4()],
      );
      db.execute('DROP TABLE $_legacy');
    }
  }

  int get count =>
      _db.select('SELECT count(*) AS n FROM $_table').single['n'] as int;

  StoredReadingDraft? load(String? id) {
    final rows = _db.select(
      '''
      SELECT id,revision,payload FROM $_table WHERE (? IS NULL OR id=?)
      ORDER BY edit_order DESC,id LIMIT 1
      ''',
      [id, id],
    );
    final row = rows.firstOrNull;
    return row == null
        ? null
        : (version: _version(row), payload: row['payload'] as String);
  }

  List<ReadingDraftListItem> list(int offset, int limit) => [
    for (final row in _db.select(
      '''
      WITH page AS (
        SELECT id,revision,edit_order,
          CASE WHEN json_valid(payload) THEN payload ELSE '{}' END AS data
        FROM $_table ORDER BY edit_order DESC,id LIMIT ? OFFSET ?
      )
      SELECT id,revision,
        CASE WHEN json_valid(json_extract(data,'\$.preview'))
          THEN json_extract(json_extract(data,'\$.preview'),'\$.title') END AS title,
        json_extract(data,'\$.targets[0].sourceName') AS source_name,
        coalesce(json_array_length(data,'\$.targets'),0) AS target_count,
        json_extract(data,'\$.targets[0].word') AS first_word,
        json_extract(data,'\$.targets[1].word') AS second_word,
        json_extract(data,'\$.targets[2].word') AS third_word
      FROM page ORDER BY edit_order DESC,id
      ''',
      [limit, offset],
    ))
      (
        version: _version(row),
        title: row['title'] is String ? row['title'] as String : null,
        sourceName: row['source_name'] is String
            ? row['source_name'] as String
            : null,
        words: [
          for (final column in ['first_word', 'second_word', 'third_word'])
            if (row[column] case final String value) value,
        ],
        targetCount: row['target_count'] as int,
      ),
  ];

  String restoreDigest() => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            for (final row in _restoreRows())
              [
                row['id'],
                row['revision'],
                row['edit_order'],
                sha256
                    .convert(utf8.encode(row['payload'] as String))
                    .toString(),
              ],
          ]),
        ),
      )
      .toString();

  void replaceForRestore(_ReadingDraftStorage current) {
    if (_db
        .select(
          '''
      SELECT 1 FROM main.sqlite_schema WHERE type='trigger' AND tbl_name=?
    ''',
          [_table],
        )
        .isNotEmpty) {
      throw const FormatException('Invalid reading draft schema');
    }
    _db.execute('DELETE FROM $_table');
    final insert = _db.prepare('''
      INSERT INTO $_table(id,revision,edit_order,payload) VALUES (?,?,?,?)
    ''');
    try {
      for (final row in current._restoreRows()) {
        insert.execute([
          row['id'] ?? const Uuid().v4(),
          row['revision'],
          row['edit_order'],
          row['payload'],
        ]);
      }
    } finally {
      insert.dispose();
    }
  }

  Iterable<Row> _restoreRows() sync* {
    final columns = _db.select('PRAGMA table_info($_table)');
    if (columns.isEmpty) return;
    final legacy = columns.any((column) => column['name'] == 'singleton');
    final statement = _db.prepare(
      legacy
          ? 'SELECT NULL AS id,1 AS revision,1 AS edit_order,payload '
                'FROM $_table WHERE singleton=1'
          : 'SELECT id,revision,edit_order,payload FROM $_table ORDER BY id',
    );
    try {
      final rows = statement.selectCursor();
      while (rows.moveNext()) {
        yield rows.current;
      }
    } finally {
      statement.dispose();
    }
  }

  ReadingDraftRevision save(String payload, ReadingDraftRevision? previous) {
    if (payload.length > 1024 * 1024) {
      throw const FormatException('Reading draft exceeds size limit');
    }
    const nextOrder = '(SELECT coalesce(max(edit_order),0)+1 FROM $_table)';
    if (previous == null) {
      final id = const Uuid().v4();
      _db.execute(
        'INSERT INTO $_table(id,revision,edit_order,payload) VALUES (?,1,$nextOrder,?)',
        [id, payload],
      );
      return (id: id, revision: 1);
    }
    final rows = _db.select(
      '''
      UPDATE $_table SET revision=revision+(payload<>?),
        edit_order=CASE WHEN payload<>? THEN $nextOrder ELSE edit_order END,
        payload=?
      WHERE id=? AND revision=? RETURNING id,revision
      ''',
      [payload, payload, payload, previous.id, previous.revision],
    );
    if (rows.isEmpty) throw const ReadingDraftConflict();
    return _version(rows.single);
  }

  void delete(ReadingDraftRevision version) {
    _db.execute('DELETE FROM $_table WHERE id=? AND revision=?', [
      version.id,
      version.revision,
    ]);
    if (_db.updatedRows != 1) throw const ReadingDraftConflict();
  }

  ReadingDraftRevision _version(Map<String, Object?> row) =>
      (id: row['id'] as String, revision: row['revision'] as int);
}

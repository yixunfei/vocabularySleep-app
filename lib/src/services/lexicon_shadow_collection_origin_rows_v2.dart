part of 'lexicon_shadow_preparation_v2.dart';

void _initializeCollectionOrigins(Database db, _CollectionOriginSource source) {
  db.execute('''CREATE TABLE origins(
    copy_word_id INTEGER PRIMARY KEY,collection_wordbook_id INTEGER NOT NULL,
    copy_study_id TEXT NOT NULL,copy_sha256 TEXT NOT NULL,
    source_word_id INTEGER,source_study_id TEXT,source_sha256 TEXT,
    source_package_id TEXT,source_revision TEXT,evidence TEXT,
    disposition TEXT NOT NULL,reason TEXT NOT NULL,
    content_equal INTEGER,remainder_equal INTEGER,duplicate_source INTEGER NOT NULL DEFAULT 0,
    relations_json TEXT NOT NULL);
  ''');
  final statement = source.identity.prepare(
    '''SELECT w.* FROM words w JOIN books b
    ON b.old_book_id=w.old_book_id WHERE b.special=1 ORDER BY w.old_word_id''',
  );
  try {
    final cursor = statement.selectCursor();
    db.execute('BEGIN IMMEDIATE');
    while (cursor.moveNext()) {
      final row = cursor.current;
      db.execute(
        '''INSERT INTO origins(copy_word_id,collection_wordbook_id,copy_study_id,
        copy_sha256,disposition,reason,relations_json) VALUES(?,?,?,?,'unclaimed','no_explicit_origin',?)''',
        [
          row['old_word_id'],
          row['old_book_id'],
          row['study_id'],
          row['raw_sha'],
          jsonEncode(
            _collectionOriginRelations(source.input, row['old_word_id'] as int),
          ),
        ],
      );
    }
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  } finally {
    statement.dispose();
  }
}

Future<void> _applyCollectionOriginClaims(
  Database ledger,
  _CollectionOriginSource source,
  String path,
) async {
  ledger.execute('BEGIN IMMEDIATE');
  try {
    await for (final claim in _mappingClaims(path)) {
      LexiconPackageManifestV2.fields(claim, {
        'copy_word_id',
        'source_word_id',
        'copy_sha256',
        'source_sha256',
        'evidence',
      });
      _applyCollectionOriginClaim(ledger, source, claim);
    }
    ledger.execute('COMMIT');
  } catch (_) {
    if (!ledger.autocommit) ledger.execute('ROLLBACK');
    rethrow;
  }
}

void _applyCollectionOriginClaim(
  Database ledger,
  _CollectionOriginSource source,
  Map claim,
) {
  final copyId = claim['copy_word_id'],
      sourceId = claim['source_word_id'],
      evidence = claim['evidence'];
  if (copyId is! int ||
      sourceId is! int ||
      copyId < 1 ||
      sourceId < 1 ||
      copyId == sourceId ||
      evidence is! String ||
      evidence.trim().isEmpty ||
      utf8.encode(evidence).length > 2048) {
    throw StateError('Invalid explicit collection origin claim');
  }
  final copies = ledger.select('SELECT * FROM origins WHERE copy_word_id=?', [
    copyId,
  ]);
  final originals = source.identity.select(
    '''SELECT w.*,b.special FROM words w JOIN books b
    ON b.old_book_id=w.old_book_id WHERE w.old_word_id=?''',
    [sourceId],
  );
  if (copies.length != 1 ||
      copies.single['source_word_id'] != null ||
      originals.length != 1 ||
      originals.single['special'] != 0 ||
      copies.single['copy_sha256'] != claim['copy_sha256'] ||
      originals.single['raw_sha'] != claim['source_sha256']) {
    throw StateError('Collection origin identity or reviewed digest mismatch');
  }
  final copy = copies.single, original = originals.single;
  final adopted = source.db.select(
    'SELECT package_id,revision FROM v2_app_word_refs WHERE word_id=?',
    [sourceId],
  );
  bool? equal, remainder;
  var reason = 'source_not_adopted';
  if (adopted.isNotEmpty) {
    final staged = source.input.select(
      'SELECT * FROM v2_shadow_content_rows WHERE old_word_id=?',
      [sourceId],
    ).single;
    final language =
        source.db.select(
              'SELECT gloss_language FROM v2_app_books WHERE wordbook_id=?',
              [original['old_book_id']],
            ).single['gloss_language']
            as String;
    try {
      final a = _collectionOriginContent(
        source.identity,
        copyId,
        copy['collection_wordbook_id'] as int,
        copy['copy_sha256'] as String,
        _adoptionBase(staged),
        language,
      );
      final b = _collectionOriginContent(
        source.identity,
        sourceId,
        original['old_book_id'] as int,
        original['raw_sha'] as String,
        _adoptionBase(staged),
        language,
      );
      equal = LexiconValueSlot(true, a.$1).sameAs(LexiconValueSlot(true, b.$1));
      remainder = LexiconValueSlot(
        true,
        a.$2,
      ).sameAs(LexiconValueSlot(true, b.$2));
      reason = equal
          ? 'origin_proven_content_equal'
          : 'origin_proven_content_differs';
    } on FormatException {
      reason = 'copy_content_unresolved';
    }
  }
  ledger.execute(
    '''UPDATE origins SET source_word_id=?,source_study_id=?,source_sha256=?,
    source_package_id=?,source_revision=?,evidence=?,disposition='claimed',reason=?,content_equal=?,remainder_equal=? WHERE copy_word_id=?''',
    [
      sourceId,
      original['study_id'],
      original['raw_sha'],
      adopted.firstOrNull?['package_id'],
      adopted.firstOrNull?['revision'],
      evidence,
      reason,
      equal == null
          ? null
          : equal
          ? 1
          : 0,
      remainder == null
          ? null
          : remainder
          ? 1
          : 0,
      copyId,
    ],
  );
}

(Map<String, Object?>, List<Object?>) _collectionOriginContent(
  Database identity,
  int id,
  int book,
  String sha,
  LexiconEntryV2 base,
  String language,
) {
  final statement = identity.prepare(
    "SELECT payload FROM raw_records WHERE kind='word' AND owner_id=? ORDER BY ordinal",
  );
  try {
    final cursor = statement.selectCursor([id]);
    Iterable<String> records() sync* {
      while (cursor.moveNext()) {
        yield cursor.current['payload'] as String;
      }
    }

    final converted = convertLexiconLegacyWordV2(
      records: records(),
      expectedLegacySha256: sha,
      oldWordId: id,
      oldBookId: book,
      upstream: base,
      glossLanguage: language,
    );
    final data = Map<String, Object?>.from(converted.current.data);
    final extensions = Map<String, Object?>.from(data['extensions'] as Map);
    final legacy = extensions.remove('legacy_storage') as Map;
    data['extensions'] = extensions;
    // Only structural locators differ by definition. Unknown typed cells and
    // original serialized values remain in the separate remainder comparison.
    final remainder = <Object?>[
      for (final row in (legacy['rows'] as List).cast<Map>())
        {'table': row['table'], 'values': row['values']},
    ];
    return (data, remainder);
  } finally {
    statement.dispose();
  }
}

void _finishCollectionOrigins(Database db) {
  db.execute(
    '''UPDATE origins SET duplicate_source=1 WHERE source_word_id IS NOT NULL AND
    (collection_wordbook_id,source_word_id) IN (SELECT collection_wordbook_id,source_word_id
    FROM origins WHERE source_word_id IS NOT NULL GROUP BY collection_wordbook_id,source_word_id HAVING count(*)>1)''',
  );
}

List<Map<String, Object?>> _collectionOriginRelations(
  Database input,
  int copyId,
) {
  String quote(String value) => '"${value.replaceAll('"', '""')}"';
  final result = <Map<String, Object?>>[];
  final tables = input.select(
    "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name",
  );
  for (final table in tables) {
    final name = table['name'] as String;
    // Content ownership and staging evidence are not independent user state.
    if (name == 'word_fields' || name == 'v2_shadow_content_rows') continue;
    final seen = <String>{};
    for (final fk in input.select('PRAGMA foreign_key_list(${quote(name)})')) {
      if (fk['table'] != 'words') continue;
      final column = fk['from'] as String;
      if (!seen.add(column)) continue;
      final exact = fk['to'] == 'id';
      final count =
          input
                  .select(
                    'SELECT count(*) AS n FROM ${quote(name)}${exact ? ' WHERE ${quote(column)}=?' : ''}',
                    exact ? [copyId] : [],
                  )
                  .single['n']
              as int;
      if (count > 0) {
        result.add({
          'table': name,
          'column': column,
          'rows': count,
          'scope': exact ? 'word_id' : 'unresolved_foreign_key',
        });
      }
    }
    if ({'practice_sessions', 'practice_session_recovery'}.contains(name)) {
      final count =
          input.select('SELECT count(*) AS n FROM ${quote(name)}').single['n']
              as int;
      if (count > 0) {
        result.add({
          'table': name,
          'rows': count,
          'scope': 'unresolved_history',
        });
      }
    }
  }
  return result;
}

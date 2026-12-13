part of 'lexicon_legacy_rollback_v2.dart';

void _prepareLegacyRollback(
  Database legacy,
  Database current,
  Database target,
  List<Row> rows,
  String destination,
) {
  final ids = rows.map((r) => r['local_id'] as int).toSet();
  final before = auditLexiconApplicationStateV2(current);
  final protected = _rollbackProtectedFields(current, before, ids);
  final expectedSchema = target
      .select(
        'SELECT type,name,tbl_name,sql FROM sqlite_master ORDER BY type,name',
      )
      .where(
        (r) =>
            !_rollbackTables.contains(r['tbl_name']) &&
            !_rollbackTriggers.contains(r['name']) &&
            r['name'] != 'v2_wordbook_scope',
      )
      .map((r) => r.values.toList())
      .toList();
  final sequences = target
      .select('SELECT rowid,name,seq FROM sqlite_sequence')
      .where((r) => !_rollbackTables.contains(r['name']))
      .map((r) => Map<String, Object?>.from(r))
      .toList();
  target.execute('PRAGMA foreign_keys=OFF; BEGIN IMMEDIATE');
  try {
    target.execute('DROP VIEW IF EXISTS v2_wordbook_scope');
    for (final name in _rollbackTriggers) {
      target.execute('DROP TRIGGER IF EXISTS ${_rq(name)}');
    }
    for (final name in _rollbackTables) {
      target.execute('DROP TABLE IF EXISTS ${_rq(name)}');
    }
    _createRollbackRelations(current, target);
    _createRollbackPracticeRelations(current, target);
    expectedSchema.addAll(
      target
          .select('SELECT type,name,tbl_name,sql FROM sqlite_master')
          .where(
            (r) =>
                _rollbackRelationTables.contains(r['tbl_name']) ||
                _rollbackPracticeTables.contains(r['tbl_name']) ||
                r['tbl_name'] == 'v2_practice_content_items' ||
                _rollbackRelationObjects.contains(r['name']),
          )
          .map((r) => r.values.toList()),
    );
    expectedSchema.sort((a, b) {
      final type = (a[0] as String).compareTo(b[0] as String);
      return type != 0 ? type : (a[1] as String).compareTo(b[1] as String);
    });
    _restoreOriginalRollbackFields(legacy, current, target, rows, destination);
    _verifyRollbackRelations(current, target);
    _verifyRollbackPracticeRelations(current, target);
    for (final row in sequences) {
      if ({
        'word_fields',
        'word_field_tags',
        'word_field_media',
      }.contains(row['name'])) {
        final maxId =
            target
                    .select(
                      'SELECT coalesce(max(id),0) n FROM ${_rq(row['name'] as String)}',
                    )
                    .single['n']
                as int;
        if (maxId > (row['seq'] as int)) row['seq'] = maxId;
      }
    }
    // Reinstate exact surviving sequence identities; normal inserts may raise
    // field maxima, but must not create gaps or rewrite another allocator.
    final actualSequences = target
        .select('SELECT rowid,name,seq FROM sqlite_sequence')
        .map((r) => Map<String, Object?>.from(r))
        .toList();
    if (jsonEncode(actualSequences) != jsonEncode(sequences)) {
      throw StateError('Unexpected rollback sequence mutation');
    }
    final after = auditLexiconShadowInputV2(target);
    final unchanged = (before['tables'] as Map).keys.cast<String>().where(
      (n) =>
          !_rollbackTables.contains(n) &&
          !_rollbackFields.contains(n) &&
          n != 'sqlite_sequence',
    );
    for (final name in unchanged) {
      if (jsonEncode((before['tables'] as Map)[name]) !=
          jsonEncode((after['tables'] as Map)[name])) {
        throw StateError('Rollback preparation changed $name');
      }
    }
    if (jsonEncode(protected) !=
            jsonEncode(_rollbackProtectedFields(target, after, ids)) ||
        jsonEncode(expectedSchema) !=
            jsonEncode(
              target
                  .select(
                    'SELECT type,name,tbl_name,sql FROM sqlite_master ORDER BY type,name',
                  )
                  .map((r) => r.values.toList())
                  .toList(),
            )) {
      throw StateError(
        'Rollback preparation changed protected fields or schema',
      );
    }
    target.execute('COMMIT');
  } catch (_) {
    if (!target.autocommit) target.execute('ROLLBACK');
    rethrow;
  } finally {
    target.execute('PRAGMA foreign_keys=ON');
  }
}

void _restoreOriginalRollbackFields(
  Database legacy,
  Database current,
  Database target,
  List<Row> rows,
  String destination,
) {
  for (final row in rows) {
    if (row['legacy_word_id'] == null) continue;
    final expected = _rollbackOriginalFields(legacy, current, row, destination);
    _insertRollbackFields(target, expected);
  }
  // A later insert trigger can alter an earlier word. Verify every restored
  // word after all inserts, before committing the preparation transaction.
  for (final row in rows) {
    if (row['legacy_word_id'] == null) {
      if (target.select('SELECT 1 FROM word_fields WHERE word_id=? LIMIT 1', [
        row['local_id'],
      ]).isNotEmpty) {
        throw StateError('Preparation unexpectedly populated a new word');
      }
      continue;
    }
    final expected = _rollbackOriginalFields(legacy, current, row, destination);
    final actual = _rollbackFieldRecords(target, row['local_id'] as int);
    if (jsonEncode(expected) != jsonEncode(actual)) {
      throw StateError('Restored field bytes or identities changed');
    }
  }
}

List<Object?> _rollbackFieldRecords(Database db, int id) {
  final records = <Object?>[];
  var table = '', bytes = 0;
  archiveShadowLegacyWordV2(db, id, (line) {
    bytes += utf8.encode(line).length;
    if (bytes > 8 * 1024 * 1024) {
      throw StateError('Rollback original word limit');
    }
    final value = jsonDecode(line);
    if (value is Map) table = value['table'] as String;
    if (table != 'words') records.add(value);
  });
  return records;
}

List<Object?> _rollbackOriginalFields(
  Database legacy,
  Database current,
  Row word,
  String destination,
) {
  final records = _rollbackFieldRecords(legacy, word['local_id'] as int);
  var table = '';
  List<String> columns = [];
  for (final record in records) {
    if (record is Map) {
      table = record['table'] as String;
      columns = (record['columns'] as List).cast<String>();
      continue;
    }
    if (table != 'word_field_media' || !hasLexiconFrozenMediaV2(current)) {
      continue;
    }
    final cells = record as List;
    final id = decodeLexiconTypedCellV2(cells[columns.indexOf('id')] as List);
    final registered = current.select(
      'SELECT * FROM v2_frozen_media WHERE legacy_media_id=?',
      [id],
    );
    if (registered.isEmpty) continue;
    final media = registered.single;
    if (media['book_id'] != word['book_id'] ||
        jsonEncode(cells[columns.indexOf('media_type')]) !=
            jsonEncode([
              'text',
              base64Encode(utf8.encode(media['media_type'] as String)),
            ]) ||
        jsonEncode(cells[columns.indexOf('media_source')]) !=
            jsonEncode([
              'text',
              base64Encode(utf8.encode(media['source'] as String)),
            ])) {
      throw StateError('Frozen rollback media lineage mismatch');
    }
    cells[columns.indexOf('media_source')] = [
      'text',
      base64Encode(
        utf8.encode(
          lexiconFrozenMediaPathV2(
            p.join(destination, 'content'),
            media['sha256'] as String,
          ),
        ),
      ),
    ];
  }
  return records;
}

void _insertRollbackFields(Database db, List<Object?> records) {
  var table = '';
  List<String> columns = [];
  List<int> indexes = [];
  for (final record in records) {
    if (record is Map) {
      table = record['table'] as String;
      columns = (record['columns'] as List).cast<String>();
      final writable = db
          .select('PRAGMA table_xinfo(${_rq(table)})')
          .where((r) => r['hidden'] == 0)
          .map((r) => r['name'])
          .toSet();
      indexes = [
        for (var i = 0; i < columns.length; i++)
          if (writable.contains(columns[i])) i,
      ];
      continue;
    }
    final cells = (record as List).cast<List>();
    db.execute(
      'INSERT INTO ${_rq(table)}(${indexes.map((i) => _rq(columns[i])).join(',')}) VALUES(${indexes.map((i) => cells[i].first == 'text' ? 'CAST(? AS TEXT)' : '?').join(',')})',
      [for (final i in indexes) decodeLexiconTypedCellV2(cells[i])],
    );
  }
}

Map<String, String> _rollbackProtectedFields(
  Database db,
  Map audit,
  Set<int> ids,
) {
  final fields = db
      .select('SELECT id,word_id FROM word_fields')
      .where((r) => ids.contains(r['word_id']))
      .map((r) => r['id'])
      .toSet();
  final result = <String, String>{};
  for (final table in _rollbackFields) {
    final metadata = (audit['tables'] as Map)[table] as Map;
    final columns = (metadata['columns'] as List).cast<String>();
    final offset = metadata['rowid'] == null ? 0 : 1;
    final index =
        columns.indexOf(table == 'word_fields' ? 'word_id' : 'word_field_id') +
        offset;
    final output = _RollbackDigestSink();
    final sink = sha256.startChunkedConversion(output);
    for (final line in readLexiconApplicationTableV2(db, table, metadata)) {
      final cells = jsonDecode(line) as List;
      final parent = decodeLexiconTypedCellV2(cells[index] as List);
      if ((table == 'word_fields' ? ids : fields).contains(parent)) continue;
      sink.add(utf8.encode('$line\n'));
    }
    sink.close();
    result[table] = output.value.toString();
  }
  return result;
}

class _RollbackDigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}

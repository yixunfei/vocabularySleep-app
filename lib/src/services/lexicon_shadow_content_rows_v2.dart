part of 'lexicon_shadow_preparation_v2.dart';

Future<List<Object?>> _convertContentRow(
  Database identity,
  _ContentReader reader,
  Row row,
) async {
  final values = <Object?>[
    row['old_word_id'],
    row['old_book_id'],
    row['study_id'],
    row['raw_sha'],
    row['package_id'],
    row['entry_id'],
    row['revision'],
    'quarantine',
    row['reason'],
    null,
    null,
    null,
    null,
    0,
  ];
  if (row['disposition'] != 'identity_bound') return values;
  // Package failures abort the job; only rejected legacy content is quarantined.
  final base = await reader.entry(row);
  final language =
      reader.package(row['old_book_id'] as int)['gloss_language'] as String;
  final statement = identity.prepare(
    "SELECT payload FROM raw_records WHERE kind='word' AND owner_id=? ORDER BY ordinal",
  );
  try {
    final cursor = statement.selectCursor([row['old_word_id']]);
    Iterable<String> records() sync* {
      while (cursor.moveNext()) {
        yield cursor.current['payload'] as String;
      }
    }

    final converted = convertLexiconLegacyWordV2(
      records: records(),
      expectedLegacySha256: row['raw_sha'] as String,
      oldWordId: row['old_word_id'] as int,
      oldBookId: row['old_book_id'] as int,
      upstream: base,
      glossLanguage: language,
    );
    if (converted.current.glossesFor(language).isEmpty) {
      values[8] = 'book_gloss_language_missing';
      return values;
    }
    values[7] = 'converted';
    values[8] = 'captured_current_content';
    values[10] = base.toJson();
    values[11] = jsonEncode(
      converted.operations.map((op) => op.toJson()).toList(),
    );
    values[12] = converted.contentSha256;
    values[13] = converted.mediaReferences;
    return values;
  } on FormatException catch (error) {
    values[8] = 'conversion_rejected';
    final message = error.message;
    values[9] = message.length > 512 ? message.substring(0, 512) : message;
    return values;
  } finally {
    statement.dispose();
  }
}

void _validateContentRows(Database db, Database identity) {
  // Check byte sizes in SQLite before materializing existing result payloads.
  if (db.select('''SELECT 1 FROM v2_shadow_content_rows WHERE
      length(CAST(base_json AS BLOB))>4194304 OR
      length(CAST(ops_json AS BLOB))>5242880 OR
      length(CAST(reason_detail AS BLOB))>2048 LIMIT 1''').isNotEmpty) {
    throw StateError('Staged content payload size limit');
  }
  final meta = db.select('SELECT * FROM v2_shadow_content_meta').single;
  var chain = _contentSeed,
      count = 0,
      converted = 0,
      quarantined = 0,
      media = 0,
      cursorId = 0;
  final statement = db.prepare(
    'SELECT * FROM v2_shadow_content_rows ORDER BY old_word_id',
  );
  try {
    final cursor = statement.selectCursor();
    while (cursor.moveNext()) {
      final row = cursor.current;
      final old = identity
          .select(
            '''SELECT w.*,b.package_id FROM words w JOIN books b
        ON b.old_book_id=w.old_book_id WHERE old_word_id=?''',
            [row['old_word_id']],
          )
          .single;
      for (final key in [
        'old_book_id',
        'study_id',
        'raw_sha',
        'package_id',
        'entry_id',
        'revision',
      ]) {
        if (row[key] != old[key]) {
          throw StateError('Staged content identity mismatch');
        }
      }
      final values = row.values.take(14).toList();
      chain = _contentChain(chain, values);
      if (chain != row['chain_sha']) {
        throw StateError('Staged content checkpoint chain mismatch');
      }
      if (_validateContentDisposition(row, old)) {
        converted++;
      } else {
        quarantined++;
      }
      media += row['media_count'] as int;
      cursorId = row['old_word_id'] as int;
      count++;
    }
  } finally {
    statement.dispose();
  }
  final expectedCount = identity.select(
    'SELECT count(*) AS n FROM words WHERE old_word_id<=?',
    [cursorId],
  ).single['n'];
  final total = identity.select('SELECT count(*) AS n FROM words').single['n'];
  if (count != expectedCount ||
      meta['cursor'] != cursorId ||
      meta['processed'] != count ||
      meta['converted'] != converted ||
      meta['quarantined'] != quarantined ||
      meta['media_count'] != media ||
      meta['chain_sha'] != chain ||
      (meta['phase'] == 'initialized' && count != 0) ||
      (meta['phase'] == 'content_staged' && count != total)) {
    throw StateError('Content checkpoint counters or prefix mismatch');
  }
}

bool _validateContentDisposition(Row row, Row old) {
  if (row['status'] == 'converted') {
    if (old['disposition'] != 'identity_bound' ||
        row['reason'] != 'captured_current_content' ||
        row['reason_detail'] != null) {
      throw StateError('Unexpected converted disposition');
    }
    _validateConvertedContent(row);
    return true;
  }
  if (row['status'] != 'quarantine' ||
      row['base_json'] != null ||
      row['ops_json'] != null ||
      row['content_sha'] != null ||
      row['media_count'] != 0 ||
      (old['disposition'] == 'quarantine'
          ? row['reason'] != old['reason']
          : !{
              'conversion_rejected',
              'book_gloss_language_missing',
            }.contains(row['reason']))) {
    throw StateError('Invalid content quarantine');
  }
  return false;
}

void _validateConvertedContent(Row row) {
  final baseJson = row['base_json'] as String,
      opsJson = row['ops_json'] as String;
  if (utf8.encode(baseJson).length > 4 * 1024 * 1024 ||
      utf8.encode(opsJson).length > 5 * 1024 * 1024) {
    throw StateError('Staged content size limit');
  }
  final base = LexiconEntryV2.fromJson(
    Map<String, Object?>.from(jsonDecode(baseJson) as Map),
  );
  if (base.entryId != row['entry_id'] ||
      base.revision != row['revision'] ||
      lexiconContentRevisionV2(base.data) != base.revision) {
    throw StateError('Staged content base mismatch');
  }
  final ops = (jsonDecode(opsJson) as List)
      .map(
        (o) => LexiconOverlayOp.fromJson(Map<String, Object?>.from(o as Map)),
      )
      .toList();
  final effective = LexiconOverlayV2.resolve(
    base: base,
    upstream: base,
    operations: ops,
  ).entry;
  if (lexiconContentRevisionV2(effective.data) != row['content_sha'] ||
      (row['media_count'] as int) < 0) {
    throw StateError('Staged overlay replay mismatch');
  }
}

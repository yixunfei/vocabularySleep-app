part of 'lexicon_shadow_audit_v2.dart';

/// Exact, typed legacy content evidence. Does not infer canonical meaning or
/// ownership from a headword, legacy UID, field label or sort position.
String archiveShadowLegacyWordV2(
  Database db,
  int wordId,
  void Function(String record) write,
) {
  if (db.autocommit ||
      wordId < 1 ||
      db.select('SELECT 1 FROM words WHERE id=?', [wordId]).length != 1) {
    throw StateError('Legacy word archive requires an existing snapshot row');
  }
  final digest = _ShadowDigest();
  final sink = sha256.startChunkedConversion(digest);
  try {
    for (final table in [
      'words',
      'word_fields',
      'word_field_styles',
      'word_field_tags',
      'word_field_media',
    ]) {
      final predicate = table == 'words'
          ? 'r.id=?'
          : table == 'word_fields'
          ? 'r.word_id=?'
          : 'r.word_field_id IN (SELECT id FROM word_fields WHERE word_id=?)';
      for (final record in _legacyRows(db, table, predicate, wordId)) {
        sink.add(utf8.encode('$record\n'));
        write(record);
      }
    }
  } finally {
    sink.close();
  }
  return digest.value!;
}

String archiveShadowLegacyBookV2(
  Database db,
  int bookId,
  void Function(String record) write,
) {
  if (db.autocommit ||
      bookId < 1 ||
      db.select('SELECT 1 FROM wordbooks WHERE id=?', [bookId]).length != 1) {
    throw StateError('Legacy book archive requires an existing snapshot row');
  }
  final digest = _ShadowDigest();
  final sink = sha256.startChunkedConversion(digest);
  try {
    for (final record in _legacyRows(db, 'wordbooks', 'r.id=?', bookId)) {
      sink.add(utf8.encode('$record\n'));
      write(record);
    }
  } finally {
    sink.close();
  }
  return digest.value!;
}

Iterable<String> _legacyRows(
  Database db,
  String table,
  String predicate,
  int id,
) sync* {
  final columns = db
      .select('PRAGMA table_xinfo(${_quote(table)})')
      .where((r) => r['hidden'] != 1)
      .map((r) => r['name'] as String)
      .toList();
  yield jsonEncode({'table': table, 'columns': columns});
  final selection = columns
      .map((column) {
        final value = 'r.${_quote(column)}';
        return "typeof($value),CASE WHEN typeof($value)='text' "
            'THEN CAST($value AS BLOB) ELSE $value END';
      })
      .join(',');
  final order = table == 'word_field_styles' ? 'word_field_id' : 'id';
  final statement = db.prepare(
    'SELECT $selection FROM ${_quote(table)} r WHERE $predicate ORDER BY r.$order',
  );
  try {
    final cursor = statement.selectCursor([id]);
    while (cursor.moveNext()) {
      final row = cursor.current;
      final encoded = jsonEncode([
        for (var i = 0; i < columns.length; i++)
          _typed(row.columnAt(i * 2) as String, row.columnAt(i * 2 + 1)),
      ]);
      if (utf8.encode(encoded).length > 4 * 1024 * 1024) {
        throw StateError('Legacy archive row size limit');
      }
      yield encoded;
    }
  } finally {
    statement.dispose();
  }
}

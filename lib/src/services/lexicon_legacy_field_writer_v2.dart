import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../models/word_field.dart';

/// Requires the caller's transaction and legacy write guard. It
/// never guesses correspondences from labels, position or same-looking text.
void reconcileLexiconLegacyFieldsV2(
  Database db,
  int wordId,
  List<WordFieldItem> fields,
) {
  if (db.autocommit) {
    throw StateError('Legacy field reconciliation requires transaction');
  }
  final old = <String, int>{};
  for (final row in db.select(
    'SELECT id,field_key FROM word_fields WHERE word_id=?',
    [wordId],
  )) {
    final key = normalizeFieldKey(row['field_key'] as String);
    if (key.isEmpty || old.containsKey(key)) {
      throw StateError('Ambiguous legacy field identity');
    }
    old[key] = row['id'] as int;
  }
  final seen = <String>{};
  final expected = <String, List<Map<String, Object?>>>{
    for (final table in [
      'word_fields',
      'word_field_styles',
      'word_field_tags',
      'word_field_media',
    ])
      table: [],
  };
  for (var index = 0; index < fields.length; index++) {
    final field = fields[index];
    if (!seen.add(field.key)) throw StateError('Duplicate materialized field');
    var id = old.remove(field.key);
    final values = [
      field.key,
      field.label,
      jsonEncode(field.value),
      field.style.isEmpty ? null : jsonEncode(field.style.toJsonMap()),
      index,
    ];
    if (id == null) {
      db.execute(
        'INSERT INTO word_fields(word_id,field_key,field_label,field_value_json,style_json,sort_order) VALUES(?,?,?,?,?,?)',
        [wordId, ...values],
      );
      id = db.lastInsertRowId;
    } else {
      db.execute(
        'UPDATE word_fields SET field_key=?,field_label=?,field_value_json=?,style_json=?,sort_order=? WHERE id=?',
        [...values, id],
      );
    }
    expected['word_fields']!.add({
      'id': id,
      'word_id': wordId,
      'field_key': values[0],
      'field_label': values[1],
      'field_value_json': values[2],
      'style_json': values[3],
      'sort_order': values[4],
    });
    final style = _reconcileStyle(db, id, field.style);
    if (style != null) expected['word_field_styles']!.add(style);
    expected['word_field_tags']!.addAll(
      _reconcileChildren(
        db,
        'word_field_tags',
        id,
        ['tag'],
        [
          for (var i = 0; i < field.tags.length; i++)
            {'tag': field.tags[i], 'sort_order': i},
        ],
      ),
    );
    expected['word_field_media']!.addAll(
      _reconcileChildren(
        db,
        'word_field_media',
        id,
        ['media_type', 'media_source'],
        [
          for (var i = 0; i < field.media.length; i++)
            {
              'media_type': field.media[i].type.name,
              'media_source': field.media[i].source.trim(),
              'media_label': field.media[i].label.trim(),
              'mime_type': field.media[i].mimeType?.trim(),
              'sort_order': i,
            },
        ],
      ),
    );
  }
  for (final id in old.values) {
    db.execute('DELETE FROM word_fields WHERE id=?', [id]);
  }
  _verifyWrittenRows(db, wordId, expected);
}

Map<String, Object?>? _reconcileStyle(
  Database db,
  int id,
  WordFieldStyle style,
) {
  if (style.isEmpty) {
    db.execute('DELETE FROM word_field_styles WHERE word_field_id=?', [id]);
    return null;
  }
  final values = [
    style.backgroundHex.trim(),
    style.borderHex.trim(),
    style.textHex.trim(),
    style.accentHex.trim(),
  ];
  if (db.select('SELECT 1 FROM word_field_styles WHERE word_field_id=?', [
    id,
  ]).isEmpty) {
    db.execute(
      'INSERT INTO word_field_styles(word_field_id,background_hex,border_hex,text_hex,accent_hex) VALUES(?,?,?,?,?)',
      [id, ...values],
    );
  } else {
    db.execute(
      'UPDATE word_field_styles SET background_hex=?,border_hex=?,text_hex=?,accent_hex=? WHERE word_field_id=?',
      [...values, id],
    );
  }
  return {
    'word_field_id': id,
    'background_hex': values[0],
    'border_hex': values[1],
    'text_hex': values[2],
    'accent_hex': values[3],
  };
}

List<Map<String, Object?>> _reconcileChildren(
  Database db,
  String table,
  int fieldId,
  List<String> identity,
  List<Map<String, Object?>> rows,
) {
  String key(Map row) => jsonEncode([for (final name in identity) row[name]]);
  final old = <String, int>{};
  for (final row in db.select('SELECT * FROM $table WHERE word_field_id=?', [
    fieldId,
  ])) {
    final id = key(row);
    if (old.containsKey(id)) {
      throw StateError('Ambiguous legacy child identity');
    }
    old[id] = row['id'] as int;
  }
  final seen = <String>{};
  final written = <Map<String, Object?>>[];
  for (final row in rows) {
    final identityKey = key(row);
    if (!seen.add(identityKey)) {
      throw StateError('Duplicate materialized child');
    }
    var id = old.remove(identityKey);
    if (id == null) {
      db.execute(
        'INSERT INTO $table(word_field_id,${row.keys.join(',')}) VALUES(?,${row.keys.map((_) => '?').join(',')})',
        [fieldId, ...row.values],
      );
      id = db.lastInsertRowId;
    } else {
      db.execute(
        'UPDATE $table SET ${row.keys.map((k) => '$k=?').join(',')} WHERE id=?',
        [...row.values, id],
      );
    }
    written.add({'id': id, 'word_field_id': fieldId, ...row});
  }
  for (final id in old.values) {
    db.execute('DELETE FROM $table WHERE id=?', [id]);
  }
  return written;
}

void _verifyWrittenRows(
  Database db,
  int wordId,
  Map<String, List<Map<String, Object?>>> expected,
) {
  for (final entry in expected.entries) {
    final table = entry.key, rows = entry.value;
    final key = table == 'word_field_styles' ? 'word_field_id' : 'id';
    final predicate = table == 'word_fields'
        ? 'word_id=?'
        : 'word_field_id IN (SELECT id FROM word_fields WHERE word_id=?)';
    // Unknown TEXT may contain non-UTF8 bytes. The typed write guard protects
    // those cells; this check must decode only the known projection columns.
    final columns = rows.isEmpty ? [key] : rows.first.keys;
    final actual = db.select(
      'SELECT ${columns.map((name) => '"$name"').join(',')} FROM $table WHERE $predicate ORDER BY $key',
      [wordId],
    );
    rows.sort((a, b) => (a[key] as int).compareTo(b[key] as int));
    if (actual.length != rows.length) {
      throw StateError('Legacy rollback child inventory changed');
    }
    for (var i = 0; i < rows.length; i++) {
      if (jsonEncode({
            for (final name in rows[i].keys) name: actual[i][name],
          }) !=
          jsonEncode(rows[i])) {
        throw StateError('Legacy rollback child identity or content changed');
      }
    }
  }
}

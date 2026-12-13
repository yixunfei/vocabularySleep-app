import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import 'isolated_application_schema.dart';

part 'lexicon_shadow_legacy_records_v2.dart';

/// Verifies the unchanged legacy domain inside a staging application copy.
/// Added staging tables are deliberately excluded from this data digest.
Map<String, Object?> auditLexiconShadowTablesV2(
  Database db,
  Iterable<String> names,
) {
  if (db.autocommit) throw StateError('Shadow table audit requires a snapshot');
  assertIsolatedApplicationConnection(db);
  final tables = db.select('PRAGMA table_list');
  return {
    for (final name in names)
      name: _auditTable(
        db,
        name,
        tables.singleWhere(
              (r) => r['schema'] == 'main' && r['name'] == name,
            )['wr'] ==
            1,
      ),
  };
}

/// Caller owns a read transaction. Includes unknown tables and typed values;
/// rowid is included when accessible because it can be an implicit identity.
Map<String, Object?> auditLexiconShadowInputV2(Database db) {
  return _auditApplicationState(db, requireLegacy: true);
}

/// Historical source evidence for the separate, explicit copy-upgrade path.
Map<String, Object?> auditLexiconHistoricalApplicationStateV2(Database db) {
  final version = readIsolatedApplicationSchemaVersion(db);
  if (!historicalApplicationSchemaVersions.contains(version)) {
    throw StateError('Unsupported historical application schema');
  }
  return _auditApplicationState(
    db,
    requireLegacy: true,
    historicalVersion: version,
  );
}

/// Exact all-domain state evidence for explicitly isolated databases. This does
/// not certify canonical package dependencies or authorize a runtime switch.
Map<String, Object?> auditLexiconApplicationStateV2(
  Database db, {
  bool allowPracticeWriterLease = false,
}) => _auditApplicationState(
  db,
  requireLegacy: false,
  allowPracticeWriterLease: allowPracticeWriterLease,
);

Map<String, Object?> _auditApplicationState(
  Database db, {
  required bool requireLegacy,
  bool allowPracticeWriterLease = false,
  int? historicalVersion,
}) {
  if (db.autocommit) throw StateError('Shadow audit requires a read snapshot');
  if (historicalVersion == null) assertIsolatedApplicationConnection(db);
  final schema = db.select(
    'SELECT type,name,tbl_name,sql FROM sqlite_master ORDER BY type,name',
  );
  final tables = schema.where((r) => r['type'] == 'table').toList();
  if (tables.length > 1024 || schema.length > 8192) {
    throw StateError('Shadow schema inventory limit');
  }
  final names = tables.map((r) => r['name'] as String).toSet();
  final required = {
    'wordbooks',
    'words',
    'word_fields',
    'word_field_styles',
    'word_field_tags',
    'word_field_media',
    'user_marks',
    'progress',
    'word_memory_events',
    'settings',
    'todos',
    'notes',
    'timer_records',
    if (historicalVersion != 7) 'downloaded_ambient_sounds',
  };
  if (!names.containsAll(required) ||
      (requireLegacy && names.contains('v2_content_meta'))) {
    throw StateError(
      'Shadow source requires a complete legacy isolated database',
    );
  }
  if (names.contains('practice_ledger_version')) {
    final versions = db.select('SELECT version FROM practice_ledger_version');
    if (versions.length != 1 || ![1, 2].contains(versions.single['version'])) {
      throw StateError('Unsupported shadow practice ledger version');
    }
  }
  if (!allowPracticeWriterLease &&
      names.contains('practice_writer_lease') &&
      db.select('SELECT 1 FROM practice_writer_lease LIMIT 1').isNotEmpty) {
    throw StateError('Shadow source contains an unreleased practice writer');
  }
  if (db.select('PRAGMA integrity_check').single.values.single != 'ok' ||
      db.select('PRAGMA foreign_key_check').isNotEmpty) {
    throw StateError('Shadow source integrity or foreign key failure');
  }
  final tableList = db.select('PRAGMA table_list');
  final report = <String, Object?>{
    'audit_version': 1,
    'user_version': db.select('PRAGMA user_version').single.values.single,
    'application_id': db.select('PRAGMA application_id').single.values.single,
    'schema_sha256': _hashJson([for (final r in schema) r.values.toList()]),
    'tables': {
      for (final table in tables)
        table['name'] as String: _auditTable(
          db,
          table['name'] as String,
          tableList.singleWhere(
                (r) => r['schema'] == 'main' && r['name'] == table['name'],
              )['wr'] ==
              1,
        ),
    },
  };
  return {...report, 'fingerprint': _hashJson(report)};
}

Map<String, Object?> _auditTable(Database db, String name, bool withoutRowid) {
  final columns = db
      .select('PRAGMA table_xinfo(${_quote(name)})')
      .where((r) => r['hidden'] != 1)
      .map((r) => r['name'] as String)
      .toList();
  final folded = columns.map((c) => c.toLowerCase()).toSet();
  final rowid = withoutRowid
      ? null
      : [
          '_rowid_',
          'rowid',
          'oid',
        ].where((c) => !folded.contains(c)).firstOrNull;
  return _auditTableProjection(db, name, columns, rowid);
}

/// Compares original columns and row keys against a new schema in a snapshot.
Map<String, Object?> auditLexiconApplicationProjectionV2(
  Database db,
  Map<String, Object?> projections,
) {
  assertIsolatedApplicationConnection(db);
  return {
    for (final entry in projections.entries)
      entry.key: _auditTableProjection(
        db,
        entry.key,
        ((entry.value as Map)['columns'] as List).cast<String>(),
        (entry.value as Map)['rowid'] as String?,
      ),
  };
}

Map<String, Object?> _auditTableProjection(
  Database db,
  String name,
  List<String> columns,
  String? rowid,
) {
  final digest = _ShadowDigest();
  final sink = sha256.startChunkedConversion(digest);
  var count = 0;
  try {
    for (final row in readLexiconApplicationTableV2(db, name, {
      'columns': columns,
      'rowid': rowid,
    })) {
      sink.add(utf8.encode('$row\n'));
      count++;
    }
  } finally {
    sink.close();
  }
  return {
    'columns': columns,
    'rowid': rowid,
    'rows': count,
    'sha256': digest.value,
  };
}

/// Stream exact typed rows using audited column/rowid metadata in the caller's
/// read snapshot. Text is emitted as raw bytes, not decoded and re-encoded.
Iterable<String> readLexiconApplicationTableV2(
  Database db,
  String name,
  Map metadata,
) sync* {
  if (db.autocommit) throw StateError('Table capture requires a snapshot');
  final columns = (metadata['columns'] as List).cast<String>();
  final rowid = metadata['rowid'] as String?;
  final expressions = [
    if (rowid != null) _quote(rowid),
    ...columns.map(_quote),
  ];
  final order = rowid != null
      ? _quote(rowid)
      : columns
            .map((c) => 'typeof(${_quote(c)}),${_quote(c)} COLLATE BINARY')
            .join(',');
  // Audit TEXT storage bytes directly, including malformed historical UTF-8.
  final selections = expressions.map(
    (e) =>
        "typeof($e),CASE WHEN typeof($e)='text' THEN CAST($e AS BLOB) ELSE $e END",
  );
  final statement = db.prepare(
    'SELECT ${selections.join(',')} FROM ${_quote(name)} ORDER BY $order',
  );
  try {
    final cursor = statement.selectCursor();
    while (cursor.moveNext()) {
      final row = cursor.current;
      final values = [
        for (var i = 0; i < expressions.length; i++)
          _typed(row.columnAt(i * 2) as String, row.columnAt(i * 2 + 1)),
      ];
      final encoded = jsonEncode(values);
      final bytes = utf8.encode('$encoded\n');
      if (bytes.length > 64 * 1024 * 1024) {
        throw StateError('Shadow audit row size limit');
      }
      yield encoded;
    }
  } finally {
    statement.dispose();
  }
}

Object _typed(String type, Object? value) {
  if (value == null) return ['null'];
  if (value is int) return ['integer', value.toString()];
  if (value is double) {
    final bytes = ByteData(8)..setFloat64(0, value, Endian.big);
    return ['real', base64Encode(bytes.buffer.asUint8List())];
  }
  if (value is List<int> && (type == 'text' || type == 'blob')) {
    return [type, base64Encode(value)];
  }
  throw StateError('Unsupported SQLite value in shadow audit');
}

String _quote(String name) => '"${name.replaceAll('"', '""')}"';
String _hashJson(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

class _ShadowDigest implements Sink<Digest> {
  String? value;
  @override
  void add(Digest data) => value = data.toString();
  @override
  void close() {}
}

part of 'lexicon_historical_application_v2.dart';

String _historicalRelease(int version) => switch (version) {
  7 => '0.3',
  9 => '0.5',
  _ => throw StateError('Unsupported historical application schema'),
};

const _version7Columns = {
  'wordbooks': {'schema_version': 'TEXT', 'metadata_json': 'TEXT'},
  'words': {
    'entry_uid': 'TEXT',
    'primary_gloss': 'TEXT',
    'schema_version': 'TEXT',
    'source_payload_json': 'TEXT',
    'sort_index': 'INTEGER DEFAULT 0',
  },
};
const _version7NewTable = 'downloaded_ambient_sounds';

String _schemaSql(String value) => value.trim().replaceAll(RegExp(r'\s+'), ' ');

Map<String, Row> _schemaObjects(Database db) => {
  for (final row in db.select(
    'SELECT type,name,tbl_name,sql FROM sqlite_master ORDER BY type,name',
  ))
    '${row['type']}:${row['name']}': row,
};

void _verifyHistoricalSchema(Database source, Database reference, int version) {
  final objects = _schemaObjects(source);
  if (objects.values.any((row) {
    final name = row['name'] as String;
    return name.startsWith('v2_') || name.startsWith('lexicon_rollback_');
  })) {
    throw StateError('Historical copy requires a legacy application');
  }
  for (final entry in _schemaObjects(reference).entries) {
    if (entry.value['type'] != 'table') continue;
    final name = entry.value['name'] as String;
    final existing = objects[entry.key];
    if (version == 7 && name == _version7NewTable) {
      if (existing != null) {
        throw StateError('Unexpected historical table $name');
      }
      continue;
    }
    var sql = entry.value['sql'] as String;
    if (version == 7) {
      for (final column in _version7Columns[name]?.keys ?? const <String>[]) {
        sql = sql.replaceFirst(
          RegExp('^[ \\t]+$column[ \\t][^\\n]+\\n', multiLine: true),
          '',
        );
      }
    }
    if (existing == null ||
        _schemaSql(existing['sql'] as String) != _schemaSql(sql)) {
      throw StateError(
        'Historical table $name does not match release ${_historicalRelease(version)}',
      );
    }
  }
}

Map<String, Object?> _upgradeHistoricalCopy(
  String path,
  LexiconApplicationCheckpointV2 original,
  Database reference,
) {
  final db = sqlite3.open(path, mode: OpenMode.readWrite);
  try {
    db.execute('PRAGMA foreign_keys=ON; BEGIN IMMEDIATE');
    final version = original.audit['user_version'] as int;
    if (version == 7) _addVersion7Columns(db);
    createApplicationSchema(db);
    db.execute('PRAGMA user_version=$applicationSchemaVersion');
    final after = auditLexiconShadowInputV2(db);
    _verifyUpgradeConservation(original, db, reference, version);
    db.execute('COMMIT');
    return after;
  } finally {
    db.dispose();
  }
}

void _addVersion7Columns(Database db) {
  for (final entry in _version7Columns.entries) {
    for (final column in entry.value.entries) {
      db.execute(
        'ALTER TABLE ${entry.key} ADD COLUMN ${column.key} ${column.value}',
      );
    }
  }
}

void _verifyUpgradeConservation(
  LexiconApplicationCheckpointV2 original,
  Database upgraded,
  Database reference,
  int version,
) {
  final before = (original.audit['tables'] as Map).cast<String, Object?>();
  final after = auditLexiconApplicationProjectionV2(upgraded, before);
  if (jsonEncode(before) != jsonEncode(after) ||
      upgraded.select('PRAGMA application_id').single.values.single !=
          original.audit['application_id']) {
    throw StateError(
      'Historical rows or database identity changed during upgrade',
    );
  }
  _verifySchemaObjects(original.db, upgraded, reference, version);
  if (version == 7) _verifyVersion7Defaults(upgraded);
}

void _verifySchemaObjects(
  Database original,
  Database upgraded,
  Database reference,
  int version,
) {
  final before = _schemaObjects(original);
  final after = _schemaObjects(upgraded);
  final expected = _schemaObjects(reference);
  final altered = version == 7
      ? _expectedVersion7Definitions(before)
      : const <String, String>{};
  final inventory = {...before.keys, ...expected.keys};
  if (after.length != inventory.length ||
      !after.keys.every(inventory.contains)) {
    throw StateError('Historical upgrade schema inventory mismatch');
  }
  for (final entry in before.entries) {
    if (altered.containsKey(entry.key)) continue;
    if (jsonEncode(entry.value.values.toList()) !=
        jsonEncode(after[entry.key]?.values.toList())) {
      throw StateError(
        'Historical schema object ${entry.key} changed during upgrade',
      );
    }
  }
  for (final entry in expected.entries) {
    final sql = altered[entry.key] ?? entry.value['sql'];
    if (sql is String &&
        _schemaSql(sql) != _schemaSql(after[entry.key]!['sql'] as String)) {
      throw StateError('Current schema object ${entry.key} mismatch');
    }
  }
}

Map<String, String> _expectedVersion7Definitions(Map<String, Row> before) {
  final probe = sqlite3.openInMemory();
  try {
    final tables = _version7Columns.keys.map((name) => 'table:$name');
    for (final table in tables) {
      probe.execute(before[table]!['sql'] as String);
    }
    _addVersion7Columns(probe);
    final result = _schemaObjects(probe);
    return {for (final table in tables) table: result[table]!['sql'] as String};
  } finally {
    probe.dispose();
  }
}

void _verifyVersion7Defaults(Database db) {
  for (final entry in _version7Columns.entries) {
    final invalid = entry.value.keys
        .map(
          (column) => column == 'sort_index'
              ? 'sort_index IS NOT 0'
              : '$column IS NOT NULL',
        )
        .join(' OR ');
    if (db
        .select('SELECT 1 FROM ${entry.key} WHERE $invalid LIMIT 1')
        .isNotEmpty) {
      throw StateError(
        'New historical columns must hold their declared defaults',
      );
    }
  }
  if (db.select('SELECT 1 FROM $_version7NewTable LIMIT 1').isNotEmpty) {
    throw StateError('Historical upgrade added records to the new table');
  }
}

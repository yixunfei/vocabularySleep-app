import 'dart:io';
import 'package:sqlite3/sqlite3.dart';

/// Fixture-only source is opened read-only. Audit rows count actual inserts.
String configureDenseSettings(String target) {
  final sourcePath = Platform.environment['DENSE_SETTINGS_SOURCE'];
  final sql = sqlite3.open(target);
  try {
    if (sourcePath != null && sourcePath.isNotEmpty) {
      final source = sqlite3.open(sourcePath, mode: OpenMode.readOnly);
      try {
        for (final key in ['favorites', 'taskWords']) {
          final row = source.select(
            'SELECT value,typeof(value) AS type FROM settings WHERE key=?',
            [key],
          ).single;
          if (row['type'] != 'text') throw StateError('Expected TEXT fixture');
          sql.execute('INSERT OR REPLACE INTO settings VALUES (?,?)', [
            key,
            row['value'],
          ]);
        }
      } finally {
        source.dispose();
      }
    }
    sql.execute('CREATE TABLE profile_settings_writes(key TEXT NOT NULL)');
    sql.execute(
      'CREATE TRIGGER profile_settings_insert AFTER INSERT ON settings '
      "WHEN NEW.key IN ('favorites','taskWords') BEGIN "
      'INSERT INTO profile_settings_writes VALUES (NEW.key); END',
    );
    return sourcePath == null || sourcePath.isEmpty
        ? 'repair'
        : 'existing_text';
  } finally {
    sql.dispose();
  }
}

Map<String, int> denseSettingsWriteCounts(String path) {
  final sql = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    return {
      for (final row in sql.select(
        'SELECT key,count(*) AS n FROM profile_settings_writes GROUP BY key',
      ))
        row['key'] as String: row['n'] as int,
    };
  } finally {
    sql.dispose();
  }
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';

Map<String, Object?> probeSettingsBinding(String root, String json) {
  final path = '$root/binding-probe.db';
  if (File(path).existsSync()) {
    throw StateError('Refusing existing binding probe');
  }
  final bytes = utf8.encode(json),
      readonly = utf8.encode(json).asUnmodifiableView();
  const modes = [
    'string',
    'bytes',
    'readonly',
    'copy_mutable',
    'conditional_same',
    'conditional_repair',
  ];
  final samples = <String, List<int>>{for (final mode in modes) mode: []};
  final sql = sqlite3.open(path);
  try {
    sql.execute('PRAGMA journal_mode=WAL');
    sql.execute('PRAGMA synchronous=NORMAL');
    sql.execute('CREATE TABLE settings(key TEXT PRIMARY KEY,value TEXT)');
    final database = AppDatabaseService.forPracticeWriter(sql, path);
    for (var round = 0; round < 9; round++) {
      for (final mode in round.isEven ? modes : modes.reversed) {
        if (mode == 'conditional_repair') {
          sql.execute("UPDATE settings SET value='[]'");
        }
        final before =
            sql.select('SELECT total_changes() AS n').single['n'] as int;
        final watch = Stopwatch()..start();
        final Object value = switch (mode) {
          'string' => json,
          'readonly' => readonly,
          'copy_mutable' => Uint8List.fromList(bytes),
          _ => bytes,
        };
        if (mode.startsWith('conditional_')) {
          database.setSettingUtf8('favorites', readonly);
        } else {
          sql.execute(
            mode == 'string'
                ? 'INSERT OR REPLACE INTO settings VALUES (?,?)'
                : 'INSERT OR REPLACE INTO settings VALUES (?,CAST(? AS TEXT))',
            ['favorites', value],
          );
        }
        watch.stop();
        final after =
            sql.select('SELECT total_changes() AS n').single['n'] as int;
        expect(after - before, mode == 'conditional_same' ? 0 : 1);
        if (round > 0) samples[mode]!.add(watch.elapsedMicroseconds);
        final row = sql
            .select('SELECT value,typeof(value) AS storage FROM settings')
            .single;
        expect(row['storage'], 'text');
        expect(row['value'], json);
      }
    }
  } finally {
    sql.dispose();
  }
  return {
    'utf8Bytes': bytes.length,
    'samplesMicros': samples,
    'limits':
        'AOT Profile isolated WAL/NORMAL probe after all measured UI stages; encoding excluded.',
  };
}

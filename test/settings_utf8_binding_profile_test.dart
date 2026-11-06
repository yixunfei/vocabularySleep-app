import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final sourcePath = Platform.environment['SETTINGS_PROFILE_SOURCE'];
  test(
    'compare identical TEXT storage with String and prepared UTF8 binding',
    () {
      final source = sqlite3.open(sourcePath!, mode: OpenMode.readOnly);
      late String json;
      try {
        json =
            source
                    .select("SELECT value FROM settings WHERE key='favorites'")
                    .single['value']
                as String;
      } finally {
        source.dispose();
      }
      final bytes = Uint8List.fromList(utf8.encode(json));
      final readOnly = bytes.asUnmodifiableView();
      final root = Directory.systemTemp.createTempSync(
        'settings-binding-profile-',
      );
      final sql = sqlite3.open('${root.path}/settings.db');
      const modes = ['string', 'bytes', 'readonly', 'copy_mutable'];
      final samples = <String, List<int>>{for (final mode in modes) mode: []};
      try {
        sql.execute('PRAGMA journal_mode=WAL');
        sql.execute('PRAGMA synchronous=NORMAL');
        sql.execute('CREATE TABLE settings(key TEXT PRIMARY KEY,value TEXT)');
        for (var round = 0; round < 9; round++) {
          for (final mode in round.isEven ? modes : modes.reversed) {
            final watch = Stopwatch()..start();
            final Object value = switch (mode) {
              'string' => json,
              'readonly' => readOnly,
              'copy_mutable' => Uint8List.fromList(bytes),
              _ => bytes,
            };
            sql.execute(
              mode == 'string'
                  ? 'INSERT OR REPLACE INTO settings VALUES (?,?)'
                  : 'INSERT OR REPLACE INTO settings VALUES (?,CAST(? AS TEXT))',
              ['favorites', value],
            );
            watch.stop();
            if (round > 0) samples[mode]!.add(watch.elapsedMicroseconds);
            final row = sql
                .select(
                  "SELECT value,typeof(value) AS type,CAST(value AS BLOB) AS bytes FROM settings WHERE key='favorites'",
                )
                .single;
            expect(row['type'], 'text');
            expect(row['value'], json);
            expect(row['bytes'], bytes);
          }
        }
        final report = Platform.environment['SETTINGS_PROFILE_REPORT'];
        if (report != null) {
          File(report).writeAsStringSync(
            const JsonEncoder.withIndent('  ').convert({
              'source': sourcePath,
              'utf8Bytes': bytes.length,
              'samplesMicros': samples,
              'limits':
                  'Host debug SQLite, isolated WAL/NORMAL target; encoding excluded. Not native UI timing.',
            }),
          );
        }
      } finally {
        sql.dispose();
        root.deleteSync(recursive: true);
      }
    },
    skip: sourcePath == null
        ? 'Set SETTINGS_PROFILE_SOURCE for opt-in probe'
        : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

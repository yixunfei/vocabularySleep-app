import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final path = Platform.environment['REAL_50K_SAFETY_BACKUP'];
  test(
    'real50k backup cache experiment preserves full integrity checks',
    () async {
      final file = File(path!);
      final before = (await sha256.bind(file.openRead()).first).toString();
      final samples = <Map<String, Object?>>[];
      int? defaultCache;
      final report = <String, Object?>{
        'sourceSha256': before,
        'sourceBytes': await file.length(),
        'samples': samples,
        'limitations':
            'Read-only existing verified backup; new SQLite connection '
            'for every sample, OS cache uncontrolled. Two samples per setting, '
            'not p95, cold-disk, full backup latency or application peak memory.',
      };
      try {
        for (final kib in <int?>[null, 8192, 32768, 32768, 8192, null]) {
          final db = sqlite3.open(path, mode: OpenMode.readOnly);
          try {
            final original = db
                .select('PRAGMA cache_size')
                .single
                .values
                .single;
            defaultCache ??= original as int;
            expect(original, defaultCache);
            if (kib != null) db.execute('PRAGMA cache_size=-$kib');
            final effective = db
                .select('PRAGMA cache_size')
                .single
                .values
                .single;
            expect(effective, kib == null ? defaultCache : -kib);
            expect(
              db.select('PRAGMA journal_mode').single.values.single,
              'delete',
            );
            expect(
              db.select('SELECT count(*) FROM words').single.values.single,
              50000,
            );
            expect(
              db
                  .select('SELECT count(*) FROM practice_writer_lease')
                  .single
                  .values
                  .single,
              0,
            );
            final watch = Stopwatch()..start();
            final result = db.select('PRAGMA integrity_check');
            watch.stop();
            expect(result, hasLength(1));
            expect(result.single.values.single, 'ok');
            samples.add({
              'requestedKiB': kib,
              'effectiveCacheSize': effective,
              'integrityMicros': watch.elapsedMicroseconds,
              'result': 'ok',
            });
          } finally {
            db.dispose();
          }
        }
        report['defaultCacheSize'] = defaultCache;
        report['rows'] = 50000;
      } finally {
        report['sourceUnchanged'] =
            (await sha256.bind(file.openRead()).first).toString() == before;
        final output = Platform.environment['SAFETY_CACHE_PROFILE_REPORT'];
        if (output != null) File(output).writeAsStringSync(jsonEncode(report));
        expect(report['sourceUnchanged'], true);
      }
    },
    skip: path == null,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

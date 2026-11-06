import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test(
    'real50k extension JSON decoder representations preserve every tree',
    () async {
      final source = File(path!);
      final before = (await sha256.bind(source.openRead()).first).toString();
      final sql = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        final rows = sql.select(
          'SELECT extension_json,CAST(extension_json AS BLOB) AS bytes '
          'FROM words ORDER BY sort_index,id',
        );
        expect(rows.length, 50000);
        final decoder = utf8.decoder.fuse(json.decoder);
        final samples = <Map<String, Object?>>[];
        String? reference;
        for (final modes in [
          ['string', 'utf8_roundtrip', 'sqlite_blob'],
          ['sqlite_blob', 'string', 'utf8_roundtrip'],
          ['utf8_roundtrip', 'sqlite_blob', 'string'],
        ]) {
          for (final mode in modes) {
            final watch = Stopwatch()..start();
            final decoded = [
              for (final row in rows)
                switch (mode) {
                  'string' => jsonDecode(row['extension_json'] as String),
                  'utf8_roundtrip' => decoder.convert(
                    utf8.encode(row['extension_json'] as String),
                  ),
                  _ => decoder.convert(row['bytes'] as List<int>),
                },
            ];
            watch.stop();
            final digest =
                (await sha256
                        .bind(
                          Stream<List<int>>.fromIterable(
                            decoded.map(
                              (v) => utf8.encode('${jsonEncode(v)}\n'),
                            ),
                          ),
                        )
                        .first)
                    .toString();
            reference ??= digest;
            expect(digest, reference);
            samples.add({
              'mode': mode,
              'decodeMicros': watch.elapsedMicroseconds,
              'treeSha256': digest,
            });
          }
        }
        final after = (await sha256.bind(source.openRead()).first).toString();
        expect(after, before);
        final report = Platform.environment['EXTENSION_JSON_REPORT'];
        if (report != null) {
          File(report).writeAsStringSync(
            jsonEncode({
              'sourceSha256': before,
              'sourceUnchanged': true,
              'samples': samples,
              'limits':
                  'Host debug decoder probe; all 50k raw texts/bytes loaded '
                  'before timing. SQLite query/UTF-8 column extraction excluded. '
                  'Roundtrip includes utf8.encode. Not native end-to-end latency.',
            }),
          );
        }
      } finally {
        sql.dispose();
      }
    },
    skip: path == null,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

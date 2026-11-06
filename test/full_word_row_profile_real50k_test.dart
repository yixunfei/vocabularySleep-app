import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test(
    'real50k row representations preserve full recovery content',
    () async {
      final source = File(path!);
      final before = (await sha256.bind(source.openRead()).first).toString();
      final db = sqlite3.open(path, mode: OpenMode.readOnly);
      final samples = <Map<String, Object?>>[];
      try {
        final ids = db
            .select('SELECT id FROM words ORDER BY sort_index,id')
            .map((r) => r['id'] as int)
            .toList();
        expect(ids.length, 50000);
        for (final copy in [true, false, false, true, true, false]) {
          var sqlMicros = 0, copyMicros = 0, decodeMicros = 0, fieldsMicros = 0;
          final words = <WordEntry>[];
          for (var offset = 0; offset < ids.length; offset += 100) {
            final batch = ids.sublist(
              offset,
              (offset + 100).clamp(0, ids.length),
            );
            final watch = Stopwatch()..start();
            final rows = db.select(
              '''SELECT id,wordbook_id,word,meaning,
            entry_uid,primary_gloss,schema_version,sort_index,extension_json,
            entry_json,source_payload_json FROM words
            WHERE id IN (${List.filled(batch.length, '?').join(',')})''',
              batch,
            );
            sqlMicros += watch.elapsedMicroseconds;
            watch.reset();
            final inputs = copy
                ? [
                    for (final row in rows)
                      <String, Object?>{
                        for (final column in rows.columnNames)
                          column: row[column],
                      },
                  ]
                : rows;
            copyMicros += watch.elapsedMicroseconds;
            final loaded = <int, WordEntry>{};
            for (final row in inputs) {
              watch.reset();
              final word = WordEntry.fromMap(row);
              decodeMicros += watch.elapsedMicroseconds;
              watch.reset();
              // The real fixture has inline fields; fail instead of skipping fallback.
              final hasFields = word.fields.isNotEmpty;
              final compact = word.compactFieldStorage();
              fieldsMicros += watch.elapsedMicroseconds;
              expect(hasFields, true);
              loaded[word.id!] = compact;
            }
            words.addAll(batch.map((id) => loaded[id]!));
          }
          final hash =
              (await sha256
                      .bind(
                        Stream.fromIterable(
                          words.map(
                            (w) =>
                                utf8.encode('${jsonEncode(w.toJsonMap())}\n'),
                          ),
                        ),
                      )
                      .first)
                  .toString();
          expect(
            hash,
            '5e2103c88123702583fcb6eb78012ac493506d0fa341b716b90b8810df7dbffa',
          );
          samples.add({
            'copyMap': copy,
            'sqlMicros': sqlMicros,
            'copyMicros': copyMicros,
            'decodeMicros': decodeMicros,
            'fieldsMicros': fieldsMicros,
            'fullContentSha256': hash,
          });
        }
      } finally {
        db.dispose();
      }
      final after = (await sha256.bind(source.openRead()).first).toString();
      expect(after, before);
      final output = Platform.environment['FULL_WORD_ROW_REPORT'];
      if (output != null) {
        File(output).writeAsStringSync(
          jsonEncode({
            'sourceSha256': before,
            'sourceUnchanged': after == before,
            'samples': samples,
            'limits':
                'Host stages with per-word timing overhead; warm OS cache, '
                'three alternating samples per mode, not native page latency or p95.',
          }),
        );
      }
    },
    skip: path == null,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

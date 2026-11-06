import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test(
    'real50k full hydration matches stored-field export reads',
    () async {
      final source = File(path!);
      final before = (await sha256.bind(source.openRead()).first).toString();
      final sql = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        final db = AppDatabaseService.forPracticeWriter(sql, path);
        final books = sql.select(
          'SELECT wordbook_id, count(*) n FROM words '
          'GROUP BY wordbook_id HAVING n=50000',
        );
        expect(books, hasLength(1));
        final book = books.single['wordbook_id'] as int;
        final raw = sql.select(
          'SELECT * FROM words WHERE wordbook_id=? '
          'ORDER BY sort_index,id',
          [book],
        );
        var changed = 0;
        var fieldCount = 0;
        final digestParts = <List<int>>[];
        for (var offset = 0; offset < 50000; offset += 100) {
          // Existing export/list path already reads the authoritative child tables.
          final expected = db.getWords(book, limit: 100, offset: offset);
          final loaded = db.getFullWordsByIds([
            for (final w in expected) w.id!,
          ]);
          for (var i = 0; i < expected.length; i++) {
            final value = expected[i];
            final expectedMap = value.toJsonMap();
            final actual = loaded[value.id]!.toJsonMap();
            expect(actual, expectedMap, reason: 'row ${offset + i}');
            fieldCount += value.fields.length;
            if (jsonEncode(WordEntry.fromMap(raw[offset + i]).toJsonMap()) !=
                jsonEncode(expectedMap)) {
              changed++;
            }
            digestParts.add(utf8.encode('${jsonEncode(actual)}\n'));
          }
        }
        final hash = (await sha256.bind(Stream.fromIterable(digestParts)).first)
            .toString();
        final storedFields = sql.select(
          'SELECT count(*) n FROM word_fields f '
          'JOIN words w ON w.id=f.word_id WHERE w.wordbook_id=?',
          [book],
        ).single['n'];
        final report = {
          'rows': 50000,
          'sourceSha256': before,
          'readOnly': true,
          'fullContentSha256': hash,
          'decodedFieldCount': fieldCount,
          'storedFieldCount': storedFields,
          'rowsDifferentFromInlineOnly': changed,
          'fullBatchEqualsStoredFieldReads': true,
          'limitations':
              'Host correctness, not page/device timing or memory peak. '
              'Oracle is pre-existing getWords table-backed read, not inline-only decoding.',
        };
        expect((await sha256.bind(source.openRead()).first).toString(), before);
        final output = Platform.environment['WORD_CONTENT_REPORT'];
        if (output != null) File(output).writeAsStringSync(jsonEncode(report));
      } finally {
        sql.dispose();
      }
    },
    skip: path == null,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/models/word_field_equivalence.dart';

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test(
    'real50k field stages preserve complete content',
    () async {
      final file = File(path!);
      final before = (await sha256.bind(file.openRead()).first).toString();
      final sql = sqlite3.open(path, mode: OpenMode.readOnly);
      final report = <String, Object?>{'sourceSha256': before};
      T measure<T>(String key, T Function() action) {
        final watch = Stopwatch()..start();
        try {
          return action();
        } finally {
          report[key] = watch.elapsedMicroseconds;
        }
      }

      try {
        final rows = sql.select('''
        SELECT id,wordbook_id,word,meaning,entry_uid,primary_gloss,
          schema_version,sort_index,extension_json,entry_json,source_payload_json
        FROM words ORDER BY sort_index,id
      ''');
        expect(rows, hasLength(50000));
        final trees = measure(
          'extensionJsonDecodeMicros',
          () => [
            for (final row in rows)
              (jsonDecode(row['extension_json'] as String) as Map)['fields'],
          ],
        );
        final parsed = measure(
          'extensionFieldParseMicros',
          () => [for (final tree in trees) parseDecodedFieldItems(tree)],
        );
        final merged = measure(
          'parsedFieldMergeMicros',
          () => [for (final fields in parsed) mergeFieldItems(fields)],
        );
        final ordered = measure(
          'parsedFieldOrderMicros',
          () => [for (final fields in parsed) orderFieldItems(List.of(fields))],
        );
        var changedAfterMerge = 0;
        for (var i = 0; i < rows.length; i++) {
          if (!equivalentWordFields(parsed[i], merged[i])) changedAfterMerge++;
          expect(equivalentWordFields(parsed[i], ordered[i]), true);
        }
        final words = measure(
          'fullWordDecodeMicros',
          () => [for (final row in rows) WordEntry.fromMap(row)],
        );
        final derived = measure(
          'firstFieldsDerivationMicros',
          () => [for (final word in words) word.fields],
        );
        final compacted = measure(
          'alreadyDerivedCompactionMicros',
          () => [for (final word in words) word.compactFieldStorage()],
        );
        var compactionCopies = 0;
        for (var i = 0; i < words.length; i++) {
          if (!identical(words[i], compacted[i])) compactionCopies++;
          expect(equivalentWordFields(derived[i], compacted[i].fields), true);
          expect(compacted[i].toJsonMap(), words[i].toJsonMap());
        }
        final digest = await sha256
            .bind(
              Stream.fromIterable([
                for (final word in words)
                  utf8.encode('${jsonEncode(word.toJsonMap())}\n'),
              ]),
            )
            .first;
        expect(
          digest.toString(),
          '5e2103c88123702583fcb6eb78012ac493506d0fa341b716b90b8810df7dbffa',
        );
        report.addAll({
          'rows': rows.length,
          'parsedFieldCount': parsed.fold<int>(
            0,
            (n, fields) => n + fields.length,
          ),
          'rowsChangedAfterAdditionalMerge': changedAfterMerge,
          'compactionCopies': compactionCopies,
          'fullContentSha256': digest.toString(),
          'fullContentEquivalent': true,
          'limitations':
              'Independent sequential host stages, not additive, '
              'not page latency, p95 or application peak memory. '
              'Compaction stage uses already-derived fields. '
              'This fixed dataset result does not prove arbitrary merge idempotence.',
        });
      } finally {
        sql.dispose();
        report['sourceUnchanged'] =
            (await sha256.bind(file.openRead()).first).toString() == before;
        final output = Platform.environment['FIELD_PROFILE_REPORT'];
        if (output != null) File(output).writeAsStringSync(jsonEncode(report));
        expect(report['sourceUnchanged'], true);
      }
    },
    skip: path == null,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

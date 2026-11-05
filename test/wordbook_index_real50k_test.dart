import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/repositories/wordbook_repository.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test(
    'real50k indexed load, traversal and stable session snapshot',
    () async {
      final source = File(path!);
      final hash = (await sha256.bind(source.openRead()).first).toString();
      final sql = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        final bookId =
            sql
                    .select('SELECT DISTINCT wordbook_id FROM words')
                    .single['wordbook_id']
                as int;
        final reference = sql.select(
          'SELECT id,word FROM words ORDER BY sort_index,id',
        );
        expect(reference, hasLength(50000));
        final repository = DatabaseWordbookRepository(
          AppDatabaseService.forPracticeWriter(sql, path),
        );
        final watch = Stopwatch()..start();
        final entries =
            await repository.getWordsLiteAsync(bookId, limit: -1)
                as IndexedWordEntries;
        final loadMicros = watch.elapsedMicroseconds;
        expect(entries.orderedIds, reference.map((row) => row['id']));
        expect(entries.retainedWordCount, lessThanOrEqualTo(60));
        final initialRetained = entries.retainedWordCount;
        final targetText = reference.last['word'] as String;
        final exactIds = repository.findWordIdsByExactText(bookId, targetText);
        expect(
          exactIds.toSet(),
          reference
              .where((row) => row['word'] == targetText)
              .map((row) => row['id'])
              .toSet(),
        );
        expect(
          repository.findWordIdsByExactText(bookId, '__missing_541__'),
          isEmpty,
        );
        expect(entries.retainedWordCount, initialRetained);

        var maxRetained = initialRetained;
        for (var i = 0; i < entries.length; i++) {
          expect(entries[i].word, reference[i]['word']);
          if (entries.retainedWordCount > maxRetained) {
            maxRetained = entries.retainedWordCount;
          }
        }
        for (var i = entries.length - 1; i >= 0; i--) {
          expect(entries[i].id, reference[i]['id']);
          expect(entries.retainedWordCount, lessThanOrEqualTo(240));
        }
        expect(maxRetained, lessThanOrEqualTo(240));
        watch.reset();
        final snapshot = await entries.snapshot();
        final snapshotMicros = watch.elapsedMicroseconds;
        expect(snapshot.map((entry) => entry.id), entries.orderedIds);
        expect(
          snapshot.map((entry) => entry.word),
          reference.map((row) => row['word']),
        );
        expect(() => snapshot.clear(), throwsUnsupportedError);
        expect(sql.select('PRAGMA integrity_check').single.values.single, 'ok');
        expect((await sha256.bind(source.openRead()).first).toString(), hash);
        final report = Platform.environment['INDEX_PROFILE_REPORT'];
        if (report != null) {
          File(report).writeAsStringSync(
            jsonEncode({
              'database': path,
              'databaseSha256': hash,
              'rows': entries.length,
              'initialRetainedWords': initialRetained,
              'maximumRetainedWords': maxRetained,
              'forwardAndReverseOrderVerified': true,
              'snapshotRows': snapshot.length,
              'loadMicrosSingleSample': loadMicros,
              'snapshotMicrosSingleSample': snapshotMicros,
              'exactTextIdentityVerified': true,
              'sourceUnchanged': true,
              'limitations':
                  'Native SQLite service test, not UI/device or peak heap. ID index is O(n); playback snapshot intentionally retains all rows. Single timings are not p95 benchmarks.',
            }),
          );
        }
      } finally {
        sql.dispose();
      }
    },
    skip: path == null,
  );
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/learning/special_collection_worker.dart';

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test(
    'real50k complete membership agrees with original full-entry scan',
    () async {
      final file = File(path!);
      final before = (await sha256.bind(file.openRead()).first).toString();
      final sql = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        final source = sql
            .select(
              'SELECT wordbook_id,COUNT(*) AS n FROM words '
              'GROUP BY wordbook_id HAVING COUNT(*)=50000 ORDER BY wordbook_id',
            )
            .first;
        final bookId = source['wordbook_id'] as int;
        final missingUidRows =
            sql.select(
                  'SELECT COUNT(*) AS n FROM words WHERE wordbook_id=? AND '
                  "length(trim(coalesce(entry_uid,'')))=0",
                  [bookId],
                ).single['n']
                as int;
        final database = AppDatabaseService.forPracticeWriter(sql, path);
        final expected = <String>{};
        final baseline = Stopwatch()..start();
        for (var offset = 0; ; offset += 100) {
          final words = database.getWords(bookId, limit: 100, offset: offset);
          expected.addAll(words.map((w) => w.collectionReferenceKey));
          if (words.length < 100) break;
        }
        baseline.stop();
        expect(expected, hasLength(50000));
        final samples = <Map<String, int>>[];
        for (var i = 0; i < 3; i++) {
          var ticks = 0;
          final timer = Timer.periodic(
            const Duration(milliseconds: 5),
            (_) => ticks++,
          );
          final watch = Stopwatch()..start();
          late SpecialCollectionKeys result;
          try {
            result = await readSpecialCollectionsInBackground(
              databasePath: path,
              favoriteBookId: bookId,
              taskBookId: bookId,
            );
          } finally {
            timer.cancel();
            watch.stop();
          }
          // Set matcher performs unordered deep comparison; use hashed exact
          // membership so the 50k oracle does not add quadratic test-only work.
          for (final keys in [result.favorites, result.tasks]) {
            expect(keys.length, expected.length);
            expect(keys.difference(expected), isEmpty);
            expect(expected.difference(keys), isEmpty);
          }
          samples.add({
            'twoBookMicros': watch.elapsedMicroseconds,
            'timerTicks': ticks,
          });
        }
        expect(sql.select('PRAGMA integrity_check').single.values.single, 'ok');
        expect((await sha256.bind(file.openRead()).first).toString(), before);
        final report = Platform.environment['SPECIAL_COLLECTION_REPORT'];
        if (report != null) {
          File(report).writeAsStringSync(
            const JsonEncoder.withIndent('  ').convert({
              'source': path,
              'sourceSha256': before,
              'bookId': bookId,
              'keysPerBook': expected.length,
              'missingTopLevelUidRows': missingUidRows,
              'baselineOneBookMicros': baseline.elapsedMicroseconds,
              'samples': samples,
              'limits':
                  'Host readonly worker; two scans of same real book, not two independent special books. '
                  'No AppState connection or frame/performance gate claim.',
            }),
          );
        }
      } finally {
        sql.dispose();
      }
    },
    skip: path == null ? 'Set REAL_50K_DATABASE for opt-in source' : false,
    // Explicit bound for opt-in full-content scans and source integrity checks.
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry_lite_decoder.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/models/practice_collection_request.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_collection_worker.dart';

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test(
    'real50k scalar collection matching agrees with full lite identities',
    () async {
      final source = File(path!);
      final before = (await sha256.bind(source.openRead()).first).toString();
      final sql = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        final rows = sql.select(
          'SELECT id,wordbook_id,word,meaning,entry_uid,primary_gloss FROM words ORDER BY sort_index,id',
        );
        expect(rows, hasLength(50000));
        final bookId = rows.first['wordbook_id'] as int;
        final ids = rows.map((row) => row['id'] as int).toList();
        final keys = {
          for (final index in [0, 25000, 49999])
            wordEntryFromLiteRow(rows[index]).collectionReferenceKey,
        };
        final oldWatch = Stopwatch()..start();
        final expected = [
          for (final row in rows)
            if (keys.contains(wordEntryFromLiteRow(row).collectionReferenceKey))
              row['id'] as int,
        ];
        oldWatch.stop();
        final service = AppDatabaseService.forPracticeWriter(sql, path);
        final watch = Stopwatch()..start();
        final actual = service.findWordIdsByCollectionKeys(bookId, ids, keys);
        watch.stop();
        final historyKeys = {
          keys.first.trim().toLowerCase(),
          wordEntryFromLiteRow(rows[49999]).word.trim().toLowerCase(),
        };
        final historyExpected = [
          for (final row in rows)
            if (historyKeys.contains(
                  wordEntryFromLiteRow(
                    row,
                  ).collectionReferenceKey.trim().toLowerCase(),
                ) ||
                historyKeys.contains(
                  wordEntryFromLiteRow(row).word.trim().toLowerCase(),
                ))
              row['id'] as int,
        ];
        final historyWatch = Stopwatch()..start();
        final historyActual = service.findWordIdsByCollectionKeys(
          bookId,
          ids,
          historyKeys,
          trackedHistory: true,
        );
        historyWatch.stop();
        expect(historyActual, historyExpected);

        expect(actual, expected);
        expect(actual, isNotEmpty);
        final repeatedMicros = <int>[];
        for (var round = 0; round < 9; round++) {
          final reverse = round.isOdd;
          final scope = reverse ? ids.reversed.toList() : ids;
          final timer = Stopwatch()..start();
          final found = service.findWordIdsByCollectionKeys(
            bookId,
            scope,
            keys,
          );
          timer.stop();
          expect(found, reverse ? expected.reversed : expected);
          if (round > 0) repeatedMicros.add(timer.elapsedMicroseconds);
        }
        expect(
          service.findWordIdsByCollectionKeys(bookId, ids, {'__missing544__'}),
          isEmpty,
        );
        expect(
          service.findWordIdsByCollectionKeys(
            bookId,
            ids.reversed.toList(),
            keys,
          ),
          expected.reversed,
        );
        final workerReport =
            Platform.environment['COLLECTION_WORKER_PROFILE_REPORT'];
        if (workerReport != null) {
          final snapshotWatch = Stopwatch()..start();
          final request = PracticeCollectionRequest(
            databasePath: path,
            wordbookId: bookId,
            orderedIds: [...ids.reversed, ids.first],
            taskKeys: keys,
            favoriteKeys: keys,
          );
          snapshotWatch.stop();
          var ticks = 0;
          final timer = Timer.periodic(
            const Duration(milliseconds: 5),
            (_) => ticks++,
          );
          final watch = Stopwatch()..start();
          late PracticeCollectionIds result;
          try {
            result = await runPracticeCollectionsInBackground(request);
          } finally {
            timer.cancel();
            watch.stop();
          }
          final ordered = [...expected.reversed, expected.first];
          expect(result.taskIds, ordered);
          expect(result.favoriteIds, ordered);
          File(workerReport).writeAsStringSync(
            jsonEncode({
              'rows': 50000,
              'scopeIds': 50001,
              'taskIds': result.taskIds,
              'favoriteIds': result.favoriteIds,
              'requestSnapshotMicros': snapshotWatch.elapsedMicroseconds,
              'asyncMicros': watch.elapsedMicroseconds,
              'timerTicks': ticks,
              'sourceSha256': before,
              'limits':
                  'Native readonly host worker, both nonempty sets each scan scope; '
                  'timer ticks do not prove page frame rate. Not yet connected to UI.',
            }),
          );
        }
        final snapshotReport =
            Platform.environment['COLLECTION_SNAPSHOT_REPORT'];
        if (snapshotReport != null) {
          final snapshotWatch = Stopwatch()..start();
          final full = await loadPracticeCollectionSnapshot(
            databasePath: path,
            wordbookId: bookId,
            orderedIds: ids,
          );
          snapshotWatch.stop();
          expect(full.map((w) => w.id), ids);
          final contentHash =
              (await sha256
                      .bind(
                        Stream.fromIterable(
                          full.map(
                            (w) =>
                                utf8.encode('${jsonEncode(w.toJsonMap())}\n'),
                          ),
                        ),
                      )
                      .first)
                  .toString();
          expect(
            contentHash,
            '5e2103c88123702583fcb6eb78012ac493506d0fa341b716b90b8810df7dbffa',
          );
          File(snapshotReport).writeAsStringSync(
            jsonEncode({
              'rows': full.length,
              'fullContentSha256': contentHash,
              'sourceSha256': before,
              'snapshotMicros': snapshotWatch.elapsedMicroseconds,
              'limits':
                  'Host full-content worker validation; no page frame-rate claim.',
            }),
          );
        }
        expect((await sha256.bind(source.openRead()).first).toString(), before);
        final report = Platform.environment['COLLECTION_PROFILE_REPORT'];
        if (report != null) {
          File(report).writeAsStringSync(
            jsonEncode({
              'rows': 50000,
              'historyMatchedIds': historyActual,
              'historyMatchMicrosSingleSample':
                  historyWatch.elapsedMicroseconds,
              'requestedKeys': keys.length,
              'matchedIds': actual,
              'repeatedMicrosAfterOneWarmup': repeatedMicros,
              'sourceSha256': before,
              'sourceUnchanged': true,
              'scalarMatchMicrosSingleSample': watch.elapsedMicroseconds,
              'preloadedRowsModelReferenceMicros': oldWatch.elapsedMicroseconds,
              'limitations':
                  'Native SQLite service and real words, synthetic sparse collection. Reference excludes SQL row fetch; scalar includes SQL. Single observations are not directly comparable p95 or UI/device/peak-memory evidence.',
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

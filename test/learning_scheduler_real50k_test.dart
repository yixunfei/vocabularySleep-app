import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/repositories/wordbook_repository.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_scheduler.dart';

class _CountingRepository extends DatabaseWordbookRepository {
  _CountingRepository(super.database);
  int pages = 0;
  int decodedRows = 0;
  int headwordIds = 0;
  @override
  List<String> getWordHeadwordsByIds(int wordbookId, List<int> ids) {
    headwordIds += ids.length;
    return super.getWordHeadwordsByIds(wordbookId, ids);
  }

  @override
  List<WordEntry> getWordsLiteByIds(int wordbookId, List<int> ids) {
    pages++;
    decodedRows += ids.length;
    return super.getWordsLiteByIds(wordbookId, ids);
  }
}

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test(
    'real50k dense schedules preserve ordering with bounded word cache',
    () async {
      final source = File(path!);
      final before = (await sha256.bind(source.openRead()).first).toString();
      final sql = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        final bookId =
            sql
                    .select('SELECT DISTINCT wordbook_id FROM words')
                    .single['wordbook_id']
                as int;
        final rows = sql.select(
          'SELECT id,word FROM words ORDER BY sort_index,id',
        );
        expect(rows, hasLength(50000));
        final ids = rows.map((row) => row['id'] as int).toList();
        final labels = {
          for (final row in rows)
            row['id'] as int: (row['word'] as String).toLowerCase(),
        };
        final now = DateTime.utc(2026, 11, 6, 12);
        final results = <Map<String, Object?>>[];
        for (final tied in [false, true]) {
          final repo = _CountingRepository(
            AppDatabaseService.forPracticeWriter(sql, path),
          );
          final entries =
              await repo.getWordsLiteAsync(bookId, limit: -1)
                  as IndexedWordEntries;
          final progress = {
            for (var i = 0; i < ids.length; i++)
              ids[i]: WordMemoryProgress(
                wordId: ids[i],
                timesPlayed: 2,
                timesCorrect: 2,
                consecutiveCorrect: 2,
                nextReview: now.subtract(Duration(minutes: tied ? 1 : i + 1)),
              ),
          };
          final expected = List<int>.of(ids)
            ..sort((a, b) {
              final dateOrder = progress[a]!.nextReview!.compareTo(
                progress[b]!.nextReview!,
              );
              return dateOrder != 0
                  ? dateOrder
                  : labels[a]!.compareTo(labels[b]!);
            });
          final watch = Stopwatch()..start();
          final schedule = const Sm2LearningScheduler().buildDailySchedule(
            scope: entries,
            progressByWordId: progress,
            dailyReviewLimit: 10,
            now: now,
          );
          watch.stop();
          expect(
            schedule.dueEntries.map((entry) => entry.id),
            expected.take(10),
          );
          expect(schedule.overflowCount, 49990);
          expect(schedule.dueNext7Days, [50000, 0, 0, 0, 0, 0, 0]);
          expect(entries.retainedWordCount, lessThanOrEqualTo(240));
          expect(repo.decodedRows, lessThanOrEqualTo(tied ? 600 : 60));
          expect(repo.headwordIds, tied ? 50000 : 0);
          results.add({
            'tiedDates': tied,
            'scalarHeadwordIds': repo.headwordIds,
            'decodedRowsAfterSeed': repo.decodedRows,
            'pageReadsAfterSeed': repo.pages,
            'retainedWords': entries.retainedWordCount,
            'elapsedMicrosSingleSample': watch.elapsedMicroseconds,
            'fullOrderReferenceMatched': true,
          });
        }
        expect((await sha256.bind(source.openRead()).first).toString(), before);
        final report = Platform.environment['SCHEDULER_PROFILE_REPORT'];
        if (report != null) {
          File(report).writeAsStringSync(
            jsonEncode({
              'databaseSha256': before,
              'rows': 50000,
              'sourceUnchanged': true,
              'cases': results,
              'limitations':
                  'Native SQLite service with real word content and synthetic dense progress, not device/UI/peak memory. Includes 60 initial seed rows separately; tied dates require linear headword reads. Timings are single observations.',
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

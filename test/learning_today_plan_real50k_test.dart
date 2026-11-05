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
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan.dart';
import 'test_support/learning_today_plan_reference.dart';

class _MeasuredRepository extends DatabaseWordbookRepository {
  _MeasuredRepository(super.database);
  int rows = 0, pages = 0, labels = 0;
  int headwordMicros = 0;
  @override
  List<WordEntry> getWordsLiteByIds(int wordbookId, List<int> ids) {
    rows += ids.length;
    pages++;
    return super.getWordsLiteByIds(wordbookId, ids);
  }

  @override
  List<String> getWordHeadwordsByIds(int wordbookId, List<int> ids) {
    labels += ids.length;
    final watch = Stopwatch()..start();
    try {
      return super.getWordHeadwordsByIds(wordbookId, ids);
    } finally {
      headwordMicros += watch.elapsedMicroseconds;
    }
  }
}

List<Object?> _signature(LearningTodayPlan plan) => [
  plan.due.map((w) => w.id).toList(),
  plan.fresh.map((w) => w.id).toList(),
  plan.queue.map((w) => w.id).toList(),
  plan.newCompleted,
  plan.reviewCompleted,
  plan.overflowCount,
  plan.goalScopeMismatch,
  plan.generatedAt,
  plan.revision,
];

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test(
    'real50k today plans match frozen queues and expose repeat costs',
    () async {
      final file = File(path!);
      final before = (await sha256.bind(file.openRead()).first).toString();
      final sql = sqlite3.open(path, mode: OpenMode.readOnly);
      final report = <String, Object?>{'sourceSha256': before};
      try {
        final rows = sql.select(
          'SELECT id,wordbook_id,word FROM words ORDER BY sort_index,id',
        );
        expect(rows, hasLength(50000));
        final book = rows.first['wordbook_id'] as int;
        final oracleWords = [
          for (final row in rows)
            WordEntry(
              id: row['id'] as int,
              wordbookId: book,
              word: row['word'] as String,
            ),
        ];
        final now = DateTime(2026, 11, 6, 12);
        final cases = <Map<String, Object?>>[];
        for (final count in [0, 100, 50000]) {
          final progress = {
            for (final word in oracleWords.take(count))
              word.id!: WordMemoryProgress(
                wordId: word.id!,
                timesPlayed: 2,
                timesCorrect: 2,
                consecutiveCorrect: 2,
                nextReview: now.subtract(const Duration(days: 1)),
              ),
          };
          final counts = {
            for (final word in oracleWords.take(count == 0 ? 0 : 10))
              word.id!: 1,
          };
          final expected = referenceTodayPlan(
            wordbookId: book,
            scope: oracleWords,
            progress: progress,
            todayAnswerCounts: counts,
            now: now,
            revision: 1,
          );
          final repo = _MeasuredRepository(
            AppDatabaseService.forPracticeWriter(sql, path),
          );
          final scope =
              await repo.getWordsLiteAsync(book, limit: -1)
                  as IndexedWordEntries;
          final runs = <Map<String, int>>[];
          for (var run = 0; run < 31; run++) {
            final oldRows = repo.rows,
                oldPages = repo.pages,
                oldLabels = repo.labels;
            final oldHeadwordMicros = repo.headwordMicros;
            final watch = Stopwatch()..start();
            final actual = buildLearningTodayPlan(
              wordbookId: book,
              scope: scope,
              progress: progress,
              todayAnswerCounts: counts,
              now: now,
              revision: 1,
            );
            watch.stop();
            expect(_signature(actual), _signature(expected));
            expect(scope.retainedWordCount, lessThanOrEqualTo(240));
            runs.add({
              'micros': watch.elapsedMicroseconds,
              'decodedRows': repo.rows - oldRows,
              'pageReads': repo.pages - oldPages,
              'headwordIds': repo.labels - oldLabels,
              'headwordMicros': repo.headwordMicros - oldHeadwordMicros,
            });
          }
          final measured = runs.skip(6).toList();
          final times = measured.map((r) => r['micros']!).toList()..sort();
          cases.add({
            'progressCount': count,
            'answerCountIds': counts.length,
            'firstCall': runs.first,
            'warmupCalls': 5,
            'measuredCalls': measured,
            'p50Micros': times[12],
            'p95Micros': times[23],
            'retainedWords': scope.retainedWordCount,
            'frozenReferenceMatched': true,
          });
        }
        report.addAll({
          'rows': 50000,
          'cases': cases,
          'limitations':
              'Real word data with synthetic progress; function/repository timing '
              'after scope seeding, not AppState counts SQL, widget layout, cold process, '
              'AOT, device p95 or heap peak. Frozen reference runs before timing.',
        });
      } finally {
        sql.dispose();
        report['sourceUnchanged'] =
            (await sha256.bind(file.openRead()).first).toString() == before;
        final output = Platform.environment['TODAY_PLAN_PROFILE_REPORT'];
        if (output != null) File(output).writeAsStringSync(jsonEncode(report));
        expect(report['sourceUnchanged'], true);
      }
    },
    skip: path == null,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

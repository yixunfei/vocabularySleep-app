import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/learning_today_plan_request.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan_worker.dart';
import 'test_support/learning_today_plan_reference.dart';

List<Object?> _signature(LearningTodayPlan plan) => [
  plan.wordbookId,
  plan.generatedAt,
  plan.revision,
  plan.queue.map((w) => w.id).toList(),
  plan.due.map((w) => w.id).toList(),
  plan.fresh.map((w) => w.id).toList(),
  plan.newCompleted,
  plan.reviewCompleted,
  plan.overflowCount,
  plan.goalScopeMismatch,
];

List<Object?> _metadata(WordEntry word) => [
  word.id,
  word.wordbookId,
  word.word,
  word.meaning,
  word.entryUid,
  word.primaryGloss,
  word.schemaVersion,
  word.sortIndex,
];

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test(
    'background real50k dense plan matches frozen reference while host ticks',
    () async {
      final file = File(path!);
      final before = (await sha256.bind(file.openRead()).first).toString();
      final sql = sqlite3.open(path, mode: OpenMode.readOnly);
      final report = <String, Object?>{'sourceSha256': before};
      try {
        final words = [
          for (final row in sql.select(
            'SELECT id,wordbook_id,word FROM words ORDER BY sort_index,id',
          ))
            WordEntry(
              id: row['id'] as int,
              wordbookId: row['wordbook_id'] as int,
              word: row['word'] as String,
            ),
        ];
        expect(words, hasLength(50000));
        final book = words.first.wordbookId;
        final now = DateTime(2026, 11, 6, 12);
        final progress = {
          for (final word in words)
            word.id!: WordMemoryProgress(
              wordId: word.id!,
              timesPlayed: 2,
              timesCorrect: 2,
              consecutiveCorrect: 2,
              nextReview: now.subtract(const Duration(days: 1)),
            ),
        };
        final pending = {for (final word in words.take(10)) word.id!: 1};
        final database = AppDatabaseService.forPracticeWriter(sql, path);
        final counts = database.learningTodayAnswerCounts(book, now);
        for (final entry in pending.entries) {
          counts.update(
            entry.key,
            (v) => v + entry.value,
            ifAbsent: () => entry.value,
          );
        }
        final expected = referenceTodayPlan(
          wordbookId: book,
          scope: words,
          progress: progress,
          todayAnswerCounts: counts,
          now: now,
          revision: 9,
        );
        final snapshotWatch = Stopwatch()..start();
        final request = LearningTodayPlanRequest(
          databasePath: path,
          wordbookId: book,
          orderedIds: words.map((w) => w.id!).toList(),
          progress: progress,
          pendingAnswerCounts: pending,
          now: now,
          revision: 9,
        );
        snapshotWatch.stop();
        final watch = Stopwatch()..start();
        var ticks = 0, last = 0, maxGap = 0;
        final timer = Timer.periodic(const Duration(milliseconds: 5), (_) {
          final current = watch.elapsedMicroseconds;
          final gap = current - last;
          if (gap > maxGap) maxGap = gap;
          last = current;
          ticks++;
        });
        late LearningTodayPlan actual;
        try {
          actual = await runLearningTodayPlanInBackground(request);
        } finally {
          timer.cancel();
          watch.stop();
        }
        expect(_signature(actual), _signature(expected));
        expect(ticks, greaterThan(0));
        final selected = database.getWordsLiteByIds(
          book,
          actual.queue.map((w) => w.id!).toList(),
        );
        expect(
          actual.queue.map(_metadata).toList(),
          selected.map(_metadata).toList(),
        );
        report.addAll({
          'rows': words.length,
          'syntheticProgress': progress.length,
          'queueSize': actual.queue.length,
          'snapshotMicros': snapshotWatch.elapsedMicroseconds,
          'backgroundMicros': watch.elapsedMicroseconds,
          'hostTicks': ticks,
          'maxHostTickGapMicros': maxGap,
          'frozenReferenceMatched': true,
          'selectedMetadataMatched': true,
          'limitations':
              'Host isolate event-loop evidence, not UI frames, AOT or device acceptance. '
              'Real words with synthetic dense progress; UI integration remains pending.',
        });
      } finally {
        sql.dispose();
        report['sourceUnchanged'] =
            (await sha256.bind(file.openRead()).first).toString() == before;
        final output = Platform.environment['TODAY_BACKGROUND_REPORT'];
        if (output != null) File(output).writeAsStringSync(jsonEncode(report));
        expect(report['sourceUnchanged'], true);
      }
    },
    skip: path == null,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

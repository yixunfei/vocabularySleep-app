import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan.dart';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_scheduler.dart';

void main() {
  const scheduler = Sm2LearningScheduler();
  final now = DateTime.utc(2026, 11, 6, 12);
  test(
    'indexed schedule exactly matches eager schedule across ties and quotas',
    () {
      final random = Random(542);
      for (var iteration = 0; iteration < 200; iteration++) {
        final words = [
          for (var i = 0; i < 250; i++)
            WordEntry(
              id: i - 1,
              wordbookId: 1,
              word: 'word${random.nextInt(15)}',
            ),
        ];
        final progress = <int, WordMemoryProgress>{
          for (final word in words)
            if (random.nextBool())
              word.id!: WordMemoryProgress(
                wordId: word.id!,
                timesPlayed: random.nextInt(4),
                timesCorrect: random.nextInt(3),
                consecutiveCorrect: random.nextInt(3),
                nextReview: random.nextInt(3) == 0
                    ? null
                    : now.add(Duration(days: random.nextInt(5) - 2)),
              ),
        };
        final indexed = IndexedWordEntries(
          orderedIds: words.map((word) => word.id!).toList(),
          initialEntries: const [],
          loadIds: (ids) => [for (final id in ids) words[id + 1]],
        );
        final limit = [-1, 0, 1, 10, 100, 300][iteration % 6];
        final quota = iteration % 15 - 2;
        final expected = scheduler.buildDailySchedule(
          scope: words,
          progressByWordId: progress,
          dailyReviewLimit: limit,
          newWordQuota: quota,
          now: now,
        );
        final actual = scheduler.buildDailySchedule(
          scope: indexed,
          progressByWordId: progress,
          dailyReviewLimit: limit,
          newWordQuota: quota,
          now: now,
        );
        expect(
          actual.dueEntries.map((word) => word.id),
          expected.dueEntries.map((word) => word.id),
          reason: 'iteration $iteration',
        );
        expect(
          actual.newEntries.map((word) => word.id),
          expected.newEntries.map((word) => word.id),
        );
        expect(actual.overflowCount, expected.overflowCount);
        expect(actual.dueNext7Days, expected.dueNext7Days);
      }
    },
  );

  test('exhausted today quota counts backlog without decoding due rows', () {
    final indexed = IndexedWordEntries(
      orderedIds: [for (var i = 1; i <= 2000; i++) i],
      initialEntries: const [],
      loadIds: (_) => throw StateError('unexpected decoding'),
    );
    final progress = {
      for (final id in indexed.orderedIds)
        id: WordMemoryProgress(
          wordId: id,
          timesPlayed: 2,
          timesCorrect: 2,
          consecutiveCorrect: 2,
          nextReview: now,
        ),
    };
    final plan = buildLearningTodayPlan(
      wordbookId: 1,
      scope: indexed,
      progress: progress,
      todayAnswerCounts: {1: 1},
      now: now,
      revision: 0,
      goal: LearningGoal(
        targetWordCount: 2000,
        deadline: now.add(const Duration(days: 2)),
        createdAt: now,
        dailyNewQuota: 0,
        dailyReviewLimit: 1,
      ),
    );
    expect(plan.reviewCompleted, 1);
    expect(plan.queue, isEmpty);
    expect(plan.overflowCount, 1999);
  });

  test(
    'today plan forwards scalar headwords without decoding all tied rows',
    () {
      var scalarReads = 0;
      var rowReads = 0;
      String label(int id) => 'word${id.toString().padLeft(5, '0')}';
      final source = IndexedWordEntries(
        orderedIds: [for (var i = 1; i <= 2000; i++) i],
        initialEntries: const [],
        loadIds: (ids) {
          rowReads += ids.length;
          return [
            for (final id in ids)
              WordEntry(id: id, wordbookId: 1, word: label(id)),
          ];
        },
        loadHeadwords: (ids) {
          scalarReads += ids.length;
          return ids.map(label).toList();
        },
      );
      final progress = {
        for (final id in source.orderedIds)
          id: WordMemoryProgress(
            wordId: id,
            timesPlayed: 2,
            timesCorrect: 2,
            consecutiveCorrect: 2,
            nextReview: now,
          ),
      };
      final plan = buildLearningTodayPlan(
        wordbookId: 1,
        scope: source,
        progress: progress,
        todayAnswerCounts: const {},
        now: now,
        revision: 0,
        goal: LearningGoal(
          targetWordCount: 2000,
          deadline: now.add(const Duration(days: 2)),
          createdAt: now,
          dailyNewQuota: 0,
          dailyReviewLimit: 10,
        ),
      );
      expect(plan.due.map((word) => word.id), [
        for (var i = 1; i <= 10; i++) i,
      ]);
      expect(plan.overflowCount, 1990);
      expect(scalarReads, 2000);
      expect(rowReads, 60);
    },
  );

  for (final tied in [false, true]) {
    test('dense indexed schedule bounds decoded rows with tied=$tied', () {
      final words = [
        for (var i = 1; i <= 2000; i++)
          WordEntry(id: i, wordbookId: 1, word: 'word$i'),
      ];
      var reads = 0;
      final indexed = IndexedWordEntries(
        orderedIds: words.map((w) => w.id!).toList(),
        initialEntries: const [],
        loadIds: (ids) {
          reads++;
          return [for (final id in ids) words[id - 1]];
        },
      );
      final progress = {
        for (final word in words)
          word.id!: WordMemoryProgress(
            wordId: word.id!,
            timesPlayed: 1,
            timesCorrect: 1,
            consecutiveCorrect: 1,
            nextReview: now.subtract(Duration(minutes: tied ? 1 : word.id!)),
          ),
      };
      final actual = scheduler.buildDailySchedule(
        scope: indexed,
        progressByWordId: progress,
        dailyReviewLimit: 10,
        now: now,
      );
      final expected = scheduler.buildDailySchedule(
        scope: words,
        progressByWordId: progress,
        dailyReviewLimit: 10,
        now: now,
      );
      expect(
        actual.dueEntries.map((w) => w.id),
        expected.dueEntries.map((w) => w.id),
      );
      expect(actual.overflowCount, 1990);
      expect(indexed.retainedWordCount, lessThanOrEqualTo(240));
      expect(reads, lessThanOrEqualTo(tied ? 44 : 1));
    });
  }
}

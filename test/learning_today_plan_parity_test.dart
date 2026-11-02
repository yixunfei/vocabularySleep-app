import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_scheduler.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan.dart';
import 'test_support/learning_today_plan_reference.dart';

void main() {
  for (final dense in [false, true]) {
    test(
      'randomized ${dense ? 'dense' : 'sparse'} plans match frozen behavior',
      () {
        final random = Random(dense ? 5281 : 5280);
        for (var sample = 0; sample < 300; sample++) {
          final now = DateTime(2026, 11, 2, sample % 24);
          final scope = [
            for (var i = 0; i < 100; i++)
              WordEntry(
                id: i % 23 == 0 ? null : random.nextInt(85) - 3,
                wordbookId: 1,
                word: 'row$i',
              ),
          ];
          final progress = <int, WordMemoryProgress>{
            for (var id = -2; id < 100; id++)
              if (random.nextInt(dense ? 2 : 10) == 0)
                id: WordMemoryProgress(
                  wordId: id,
                  timesPlayed: random.nextInt(6),
                  timesCorrect: random.nextInt(4),
                  consecutiveCorrect: random.nextInt(3),
                  lastPlayed: random.nextBool()
                      ? now.subtract(Duration(days: random.nextInt(3))).toUtc()
                      : null,
                  nextReview: random.nextBool()
                      ? now
                            .add(Duration(hours: random.nextInt(100) - 48))
                            .toUtc()
                      : null,
                ),
          };
          final counts = <int, int>{
            for (var id = -2; id < 100; id++)
              if (random.nextInt(10) == 0) id: random.nextInt(5) - 1,
          };
          final goal = LearningGoal(
            targetWordCount: 100,
            deadline: now.add(const Duration(days: 20)),
            createdAt: now,
            dailyNewQuota: [0, 1, 10, 200][random.nextInt(4)],
            dailyReviewLimit: [0, 1, 10, 200][random.nextInt(4)],
            scopeWordbookId: sample % 7 == 0 ? 2 : null,
          );
          final expected = referenceTodayPlan(
            wordbookId: 1,
            scope: scope,
            progress: progress,
            todayAnswerCounts: counts,
            now: now,
            revision: sample,
            goal: goal,
          );
          final actual = buildLearningTodayPlan(
            wordbookId: 1,
            scope: scope,
            progress: progress,
            todayAnswerCounts: counts,
            now: now,
            revision: sample,
            goal: goal,
          );
          expect(actual.queue, expected.queue, reason: 'sample $sample');
          expect(actual.due, expected.due);
          expect(actual.fresh, expected.fresh);
          expect(
            [
              actual.newCompleted,
              actual.reviewCompleted,
              actual.overflowCount,
              actual.goalScopeMismatch,
              actual.generatedAt,
              actual.revision,
            ],
            [
              expected.newCompleted,
              expected.reviewCompleted,
              expected.overflowCount,
              expected.goalScopeMismatch,
              expected.generatedAt,
              expected.revision,
            ],
          );
        }
      },
    );
  }

  test(
    'queue-only path consumes lazy scope once and keeps forecast opt-in',
    () {
      var iterations = 0;
      Iterable<WordEntry> scope() sync* {
        iterations++;
        for (var i = 1; i <= 100; i++) {
          yield WordEntry(id: i, wordbookId: 1, word: 'word$i');
        }
      }

      final now = DateTime(2026, 11, 2);
      final progress = {
        100: const WordMemoryProgress(wordId: 100, timesPlayed: 1),
      };
      final queue = const Sm2LearningScheduler().buildDailySchedule(
        scope: scope(),
        progressByWordId: progress,
        newWordQuota: 2,
        now: now,
        includeDueForecast: false,
      );
      expect(iterations, 1);
      expect(queue.newEntries.map((e) => e.id), [1, 2]);
      expect(queue.dueEntries.single.id, 100);
      expect(queue.dueNext7Days, isEmpty);
      final full = const Sm2LearningScheduler().buildDailySchedule(
        scope: scope(),
        progressByWordId: progress,
        newWordQuota: 2,
        now: now,
      );
      expect(iterations, 3);
      expect(full.dueNext7Days, [1, 0, 0, 0, 0, 0, 0]);
      expect(full.queue.map((e) => e.id), queue.queue.map((e) => e.id));
      expect(() => queue.newEntries.clear(), throwsUnsupportedError);
    },
  );
}

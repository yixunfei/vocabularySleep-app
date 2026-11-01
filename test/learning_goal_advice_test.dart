import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_goal_advice.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_progress_service.dart';

void main() {
  final now = DateTime(2026, 11, 1, 12);
  LearningGoal goal({int target = 100, int quota = 2, int days = 10}) =>
      LearningGoal(
        targetWordCount: target,
        dailyNewQuota: quota,
        deadline: now.add(Duration(days: days)),
        createdAt: now.subtract(const Duration(days: 30)),
      );
  const lanes = LaneDistribution(newCount: 100, masteredCount: 20);

  test('remaining target yields an explicit bounded quota suggestion', () {
    final value = LearningGoalAdvice.evaluate(
      goal: goal(),
      lanes: lanes,
      now: now,
    );
    expect(value.status, LearningGoalAdviceStatus.quotaTooLow);
    expect(value.remainingWords, 80);
    expect(value.requiredDailyNew, 8);
    expect(value.suggestedQuota, 8);
  });
  test('quota at the estimated need is within quota without adoption', () {
    final value = LearningGoalAdvice.evaluate(
      goal: goal(quota: 8),
      lanes: lanes,
      now: now,
    );
    expect(value.status, LearningGoalAdviceStatus.withinQuota);
    expect(value.suggestedQuota, isNull);
  });
  test('a higher quota can be reduced only through explicit adoption', () {
    final value = LearningGoalAdvice.evaluate(
      goal: goal(quota: 20),
      lanes: lanes,
      now: now,
    );
    expect(value.status, LearningGoalAdviceStatus.withinQuota);
    expect(value.suggestedQuota, 8);
  });
  test(
    'unavailable scope cannot become a misleading zero-progress estimate',
    () {
      final value = LearningGoalAdvice.evaluate(
        goal: goal(),
        lanes: null,
        now: now,
      );
      expect(value.status, LearningGoalAdviceStatus.scopeUnavailable);
      expect(value.suggestedQuota, isNull);
    },
  );
  test('insufficient inventory has priority over a feasible numeric quota', () {
    final value = LearningGoalAdvice.evaluate(
      goal: goal(),
      lanes: const LaneDistribution(newCount: 2),
      now: now,
    );
    expect(value.status, LearningGoalAdviceStatus.insufficientWords);
    expect(value.availableWords, 2);
    expect(value.suggestedQuota, isNull);
  });
  test(
    'completion remains complete after the deadline or with paused new words',
    () {
      final value = LearningGoalAdvice.evaluate(
        goal: goal(target: 10, quota: 0, days: -1),
        lanes: lanes,
        now: now,
      );
      expect(value.status, LearningGoalAdviceStatus.completed);
      expect(value.remainingWords, 0);
      expect(value.suggestedQuota, isNull);
    },
  );
  test('deadline day and expired goals request a deadline change', () {
    for (final days in [0, -1]) {
      final value = LearningGoalAdvice.evaluate(
        goal: goal(days: days),
        lanes: lanes,
        now: now,
      );
      expect(value.status, LearningGoalAdviceStatus.deadlineReached);
      expect(value.suggestedQuota, isNull);
    }
  });
  test('paused new words can be resumed only by explicit adoption', () {
    final source = goal(quota: 0);
    final value = LearningGoalAdvice.evaluate(
      goal: source,
      lanes: lanes,
      now: now,
    );
    expect(value.suggestedQuota, 8);
    expect(source.dailyNewQuota, 0);
  });
  test('oversized needs never suggest a silently clamped quota', () {
    final value = LearningGoalAdvice.evaluate(
      goal: goal(target: 10000, days: 1),
      lanes: const LaneDistribution(newCount: 10000),
      now: now,
    );
    expect(value.requiredDailyNew, 10000);
    expect(value.status, LearningGoalAdviceStatus.quotaTooLow);
    expect(value.suggestedQuota, isNull);
  });
}

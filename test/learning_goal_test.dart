import 'package:flutter_test/flutter_test.dart';

import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';

LearningGoal _goal({
  int target = 600,
  int dailyNewQuota = 20,
  int dailyReviewLimit = 100,
  DateTime? createdAt,
  DateTime? deadline,
}) {
  final created = createdAt ?? DateTime(2026, 10, 1);
  return LearningGoal(
    targetWordCount: target,
    deadline: deadline ?? DateTime(2026, 10, 31),
    createdAt: created,
    dailyNewQuota: dailyNewQuota,
    dailyReviewLimit: dailyReviewLimit,
  );
}

void main() {
  final now = DateTime(2026, 10, 7, 12);

  group('LearningGoal validity', () {
    test('valid when target positive and deadline after creation', () {
      expect(_goal().isValid, isTrue);
    });

    test('invalid when target is zero or deadline is not after creation', () {
      expect(_goal(target: 0).isValid, isFalse);
      expect(
        _goal(
          createdAt: DateTime(2026, 10, 31),
          deadline: DateTime(2026, 10, 1),
        ).isValid,
        isFalse,
      );
    });
  });

  group('LearningGoal.remainingDays', () {
    test('counts the calendar date difference', () {
      // 10/7 → 10/31 共 24 天。
      expect(_goal().remainingDays(now), 24);
    });

    test('returns zero when past deadline', () {
      expect(_goal(deadline: DateTime(2026, 10, 1)).remainingDays(now), 0);
    });
  });

  group('LearningGoal.dailyNewTarget', () {
    test('spreads remaining words over remaining days', () {
      // 剩余 600 词 / 24 天 = 25，但受配额 20 限制。
      expect(_goal(target: 600, dailyNewQuota: 20).dailyNewTarget(now, 0), 20);
      // 剩余 100 词 / 24 天 ≈ 5（低于配额，按实际）。
      expect(_goal(target: 100, dailyNewQuota: 20).dailyNewTarget(now, 0), 5);
    });

    test('returns zero when goal already met', () {
      expect(_goal(target: 100).dailyNewTarget(now, 100), 0);
    });

    test('paused new-word quota stays zero before and after the deadline', () {
      final goal = _goal(dailyNewQuota: 0);
      expect(goal.dailyNewTarget(now, 0), 0);
      expect(goal.dailyNewTarget(DateTime(2026, 11, 1), 0), 0);
    });

    test('piles remaining onto today when past deadline', () {
      final goal = _goal(target: 100, deadline: DateTime(2026, 10, 1));
      expect(goal.dailyNewTarget(now, 60), 40);
    });
  });

  group('LearningGoal.completionRatio', () {
    test('clamps between 0 and 1', () {
      expect(_goal(target: 100).completionRatio(40), 0.4);
      expect(_goal(target: 100).completionRatio(0), 0);
      expect(_goal(target: 100).completionRatio(150), 1);
    });
  });

  group('LearningGoal.isAchievable', () {
    test('achievable when daily need fits quota', () {
      // 100 词 / 24 天 ≈ 5 ≤ 20。
      expect(
        _goal(target: 100, dailyNewQuota: 20).isAchievable(now, 0),
        isTrue,
      );
    });

    test('not achievable when daily need exceeds quota', () {
      // 600 词 / 24 天 = 25 > 20。
      expect(
        _goal(target: 600, dailyNewQuota: 20).isAchievable(now, 0),
        isFalse,
      );
    });

    test('not achievable with zero new-word quota and remaining words', () {
      expect(
        _goal(target: 100, dailyNewQuota: 0).isAchievable(now, 10),
        isFalse,
      );
    });

    test('past deadline is achievable only if already met', () {
      final goal = _goal(
        target: 100,
        createdAt: DateTime(2026, 9, 1),
        deadline: DateTime(2026, 10, 1),
      );
      expect(goal.isAchievable(now, 100), isTrue);
      expect(goal.isAchievable(now, 90), isFalse);
    });
  });

  group('LearningGoal storage', () {
    test('toMap/fromMap round-trips all fields', () {
      final goal = LearningGoal(
        targetWordCount: 600,
        deadline: DateTime(2026, 12, 31),
        createdAt: DateTime(2026, 10, 1),
        dailyNewQuota: 15,
        dailyReviewLimit: 80,
        scopeWordbookId: 42,
      );
      final restored = LearningGoal.fromMap(goal.toMap());

      expect(restored.targetWordCount, 600);
      expect(restored.deadline, DateTime(2026, 12, 31));
      expect(restored.createdAt, DateTime(2026, 10, 1));
      expect(restored.dailyNewQuota, 15);
      expect(restored.dailyReviewLimit, 80);
      expect(restored.scopeWordbookId, 42);
    });

    test('fromMap tolerates missing optional fields', () {
      final restored = LearningGoal.fromMap(const <String, Object?>{
        'targetWordCount': 100,
        'deadline': '2026-12-31T00:00:00.000',
        'createdAt': '2026-10-01T00:00:00.000',
      });
      expect(restored.dailyNewQuota, 10);
      expect(restored.dailyReviewLimit, 100);
      expect(restored.scopeWordbookId, isNull);
    });
  });
}

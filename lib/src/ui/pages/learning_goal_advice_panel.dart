import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/learning_goal.dart';
import '../../services/learning/learning_goal_advice.dart';
import '../../services/learning/learning_progress_service.dart';

class LearningGoalAdvicePanel extends StatelessWidget {
  const LearningGoalAdvicePanel({
    super.key,
    required this.i18n,
    required this.goal,
    required this.lanes,
    this.onAdopt,
  });

  final AppI18n i18n;
  final LearningGoal goal;
  final LaneDistribution? lanes;
  final ValueChanged<int>? onAdopt;

  @override
  Widget build(BuildContext context) {
    final advice = LearningGoalAdvice.evaluate(
      goal: goal,
      lanes: lanes,
      now: DateTime.now(),
    );
    final quota = advice.suggestedQuota;
    final key = switch (advice.status) {
      LearningGoalAdviceStatus.scopeUnavailable =>
        'practice.learning.advice_scope_unavailable',
      LearningGoalAdviceStatus.completed =>
        'practice.learning.advice_completed',
      LearningGoalAdviceStatus.insufficientWords =>
        'practice.learning.advice_insufficient',
      LearningGoalAdviceStatus.deadlineReached =>
        'practice.learning.advice_deadline',
      LearningGoalAdviceStatus.quotaTooLow =>
        'practice.learning.advice_low_quota',
      LearningGoalAdviceStatus.withinQuota => 'practice.learning.advice_within',
    };
    return Column(
      key: const ValueKey('learning-goal-advice'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          i18n.t(
            key,
            params: {
              'available': advice.availableWords,
              'target': goal.targetWordCount,
              'remaining': advice.remainingWords,
              'required': advice.requiredDailyNew,
              'quota': goal.dailyNewQuota,
            },
          ),
        ),
        const SizedBox(height: 6),
        Text(
          i18n.t('practice.learning.advice_estimate_hint'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (onAdopt != null && quota != null)
          TextButton(
            key: const ValueKey('goal-adopt-quota'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => onAdopt!(quota),
            child: Text(
              i18n.t(
                'practice.learning.advice_adopt',
                params: {'quota': quota},
              ),
            ),
          ),
      ],
    );
  }
}

import '../../models/learning_goal.dart';
import 'learning_progress_service.dart';

enum LearningGoalAdviceStatus {
  scopeUnavailable,
  completed,
  insufficientWords,
  deadlineReached,
  quotaTooLow,
  withinQuota,
}

/// A quota estimate, never a promise of mastery or a replacement scheduler.
class LearningGoalAdvice {
  const LearningGoalAdvice({
    required this.status,
    this.remainingWords = 0,
    this.requiredDailyNew = 0,
    this.availableWords = 0,
    this.currentQuota = 0,
  });

  final LearningGoalAdviceStatus status;
  final int remainingWords;
  final int requiredDailyNew;
  final int availableWords;
  final int currentQuota;

  int? get suggestedQuota =>
      (status == LearningGoalAdviceStatus.quotaTooLow ||
              status == LearningGoalAdviceStatus.withinQuota) &&
          requiredDailyNew > 0 &&
          requiredDailyNew <= 500 &&
          requiredDailyNew != currentQuota
      ? requiredDailyNew
      : null;

  factory LearningGoalAdvice.evaluate({
    required LearningGoal goal,
    required LaneDistribution? lanes,
    required DateTime now,
  }) {
    if (lanes == null) {
      return const LearningGoalAdvice(
        status: LearningGoalAdviceStatus.scopeUnavailable,
      );
    }
    final remaining = (goal.targetWordCount - lanes.masteredCount)
        .clamp(0, goal.targetWordCount)
        .toInt();
    final days = goal.remainingDays(now);
    final required = remaining == 0
        ? 0
        : days <= 0
        ? remaining
        : (remaining / days).ceil();
    final status = remaining == 0
        ? LearningGoalAdviceStatus.completed
        : goal.targetWordCount > lanes.totalCount
        ? LearningGoalAdviceStatus.insufficientWords
        : days <= 0
        ? LearningGoalAdviceStatus.deadlineReached
        : required > goal.dailyNewQuota
        ? LearningGoalAdviceStatus.quotaTooLow
        : LearningGoalAdviceStatus.withinQuota;
    return LearningGoalAdvice(
      status: status,
      remainingWords: remaining,
      requiredDailyNew: required,
      availableWords: lanes.totalCount,
      currentQuota: goal.dailyNewQuota,
    );
  }
}

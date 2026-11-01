/// 学习进度聚合服务：从既有 SM-2 进度与会话历史只读推导报告。
///
/// [风险] 本服务只读，不写入任何状态。词道分布直接读
/// `WordMemoryProgress.memoryState`（由 SM-2 计算），不重新判定；
/// 学习习惯优先消费已提交每日台账摘要；没有台账输入时保留完成会话的
/// 自然日推导。今天或昨天须有实际答题，空日与未来记录不延长连续天数。
library;

import '../../models/practice_session_record.dart';
import '../../models/word_memory_progress.dart';
import '../../models/learning_activity_summary.dart';

/// 词道分布：memoryState → 词数。
class LaneDistribution {
  const LaneDistribution({
    this.newCount = 0,
    this.learningCount = 0,
    this.familiarCount = 0,
    this.masteredCount = 0,
  });

  /// 从未练习（无进度记录）的词数。
  final int newCount;
  final int learningCount;
  final int familiarCount;
  final int masteredCount;

  int get trackedCount => learningCount + familiarCount + masteredCount;

  int get totalCount => newCount + trackedCount;
}

/// 学习进度报告（某一时刻的快照）。
class LearningProgressReport {
  const LearningProgressReport({
    required this.generatedAt,
    required this.currentStreakDays,
    required this.laneDistribution,
    required this.dueToday,
    required this.dueNext7Days,
    required this.reviewedToday,
    required this.masteredTowardGoal,
  });

  final DateTime generatedAt;

  /// 连续学习天数（今天或昨天有记录才连续）。
  final int currentStreakDays;

  final LaneDistribution laneDistribution;

  /// 今天到期（含逾期）的词数。
  final int dueToday;

  /// 未来 7 天每天到期词数；索引 0 = 今天。
  final List<int> dueNext7Days;

  /// 今天已答题次数（含未完成会话和同词重复题位）。
  final int reviewedToday;

  /// 目标范围内已达 mastered 的词数（目标完成度分子）。
  final int masteredTowardGoal;
}

abstract class LearningProgressService {
  /// 聚合一份报告。
  ///
  /// - [scopeWordIds]：目标/报告范围内的词 id（如当前词本）。
  /// - [progressByWordId]：词 id → SM-2 进度（只读）。
  /// - [sessionHistory]：全部会话历史（只读）。
  /// - [activity]：全局已提交日摘要，优先用于学习习惯指标，不改变词书范围。
  /// - [now]：可注入时间，便于测试跨日边界。
  LearningProgressReport buildReport({
    required List<int> scopeWordIds,
    required Map<int, WordMemoryProgress> progressByWordId,
    required List<PracticeSessionRecord> sessionHistory,
    LearningActivitySummary? activity,
    DateTime? now,
  });
}

class DefaultLearningProgressService implements LearningProgressService {
  const DefaultLearningProgressService();

  @override
  LearningProgressReport buildReport({
    required List<int> scopeWordIds,
    required Map<int, WordMemoryProgress> progressByWordId,
    required List<PracticeSessionRecord> sessionHistory,
    LearningActivitySummary? activity,
    DateTime? now,
  }) {
    final referenceTime = now ?? DateTime.now();
    // Encode calendar dates in UTC to keep day arithmetic independent of DST.
    final dayStart = DateTime.utc(
      referenceTime.year,
      referenceTime.month,
      referenceTime.day,
    );

    final distribution = _buildLaneDistribution(scopeWordIds, progressByWordId);
    final duePerDay = _buildDuePerDay(
      scopeWordIds,
      progressByWordId,
      dayStart,
      7,
    );
    final streak =
        activity?.currentStreakDays ??
        _computeStreakDays(sessionHistory, dayStart);
    final reviewedToday =
        activity?.reviewedToday ??
        _countReviewedOnDay(sessionHistory, dayStart);

    return LearningProgressReport(
      generatedAt: referenceTime,
      currentStreakDays: streak,
      laneDistribution: distribution,
      dueToday: duePerDay.isEmpty ? 0 : duePerDay.first,
      dueNext7Days: duePerDay,
      reviewedToday: reviewedToday,
      masteredTowardGoal: distribution.masteredCount,
    );
  }

  LaneDistribution _buildLaneDistribution(
    List<int> scopeWordIds,
    Map<int, WordMemoryProgress> progressByWordId,
  ) {
    var newCount = 0;
    var learningCount = 0;
    var familiarCount = 0;
    var masteredCount = 0;
    for (final wordId in scopeWordIds) {
      final progress = progressByWordId[wordId];
      if (progress == null || !progress.isTracked) {
        newCount += 1;
        continue;
      }
      switch (progress.memoryState) {
        case 'mastered':
          masteredCount += 1;
        case 'familiar':
          familiarCount += 1;
        default:
          learningCount += 1;
      }
    }
    return LaneDistribution(
      newCount: newCount,
      learningCount: learningCount,
      familiarCount: familiarCount,
      masteredCount: masteredCount,
    );
  }

  List<int> _buildDuePerDay(
    List<int> scopeWordIds,
    Map<int, WordMemoryProgress> progressByWordId,
    DateTime dayStart,
    int days,
  ) {
    final counts = List<int>.filled(days < 1 ? 1 : days, 0);
    for (final wordId in scopeWordIds) {
      final progress = progressByWordId[wordId];
      if (progress == null || !progress.isTracked) {
        continue;
      }
      final nextReview = progress.nextReview?.toLocal();
      if (nextReview == null ||
          progress.timesCorrect <= 0 ||
          progress.consecutiveCorrect <= 0) {
        counts[0] += 1;
        continue;
      }
      final reviewDay = DateTime.utc(
        nextReview.year,
        nextReview.month,
        nextReview.day,
      );
      var index = reviewDay.difference(dayStart).inDays;
      if (index < 0) {
        index = 0; // 逾期归入今天。
      }
      if (index < counts.length) {
        counts[index] += 1;
      }
    }
    return List<int>.unmodifiable(counts);
  }

  int _computeStreakDays(
    List<PracticeSessionRecord> sessionHistory,
    DateTime dayStart,
  ) {
    final practicedDays = <DateTime>{};
    for (final record in sessionHistory) {
      final at = record.practicedAt;
      if (record.total <= 0) {
        continue; // 空会话不算学习日。
      }
      practicedDays.add(DateTime.utc(at.year, at.month, at.day));
    }
    if (practicedDays.isEmpty) {
      return 0;
    }

    // 连续起点：今天有记录从今天起算，否则昨天有记录从昨天起算。
    var cursor = practicedDays.contains(dayStart)
        ? dayStart
        : dayStart.subtract(const Duration(days: 1));
    if (!practicedDays.contains(cursor)) {
      return 0;
    }
    var streak = 0;
    while (practicedDays.contains(cursor)) {
      streak += 1;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return streak;
  }

  int _countReviewedOnDay(
    List<PracticeSessionRecord> sessionHistory,
    DateTime dayStart,
  ) {
    var reviewed = 0;
    for (final record in sessionHistory) {
      final at = record.practicedAt;
      final day = DateTime.utc(at.year, at.month, at.day);
      if (day == dayStart) {
        reviewed += record.total < 0 ? 0 : record.total;
      }
    }
    return reviewed;
  }
}

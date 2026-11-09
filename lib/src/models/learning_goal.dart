/// 学习目标模型：词数目标、期限与每日配额的纯数据与推导。
///
/// [风险] 本模型只承载数据与纯推导，不含展示文案、不持久化、
/// 不依赖 SM-2。「3 步内建立可执行目标」的 UI 流程在后续切片实现，
/// 这里只保证目标数据可序列化、进度可计算。
library;

class LearningGoal {
  const LearningGoal({
    required this.targetWordCount,
    required this.deadline,
    required this.createdAt,
    this.dailyNewQuota = 10,
    this.dailyReviewLimit = 100,
    this.scopeWordbookId,
  });

  /// 目标掌握的词数。
  final int targetWordCount;

  /// 目标期限（自然日结尾）。
  final DateTime deadline;

  /// 目标创建时间。
  final DateTime createdAt;

  /// 每日新词配额（<= 0 表示不安排新词）。
  final int dailyNewQuota;

  /// 每日复习上限（<= 0 表示不设限）。
  final int dailyReviewLimit;

  /// 目标限定的词本 id；null 表示当前选中范围。
  final int? scopeWordbookId;

  bool get isValid => targetWordCount > 0 && deadline.isAfter(createdAt);

  /// 从今天到期限的自然日差；期限当天及之后返回 0。
  int remainingDays(DateTime now) {
    final today = DateTime.utc(now.year, now.month, now.day);
    final end = DateTime.utc(deadline.year, deadline.month, deadline.day);
    final days = end.difference(today).inDays;
    return days < 0 ? 0 : days;
  }

  /// 为达成目标每日需要新学的词数（按剩余天数均摊剩余词数）。
  /// [masteredCount] 是当前已达到掌握态的词数。
  int dailyNewTarget(DateTime now, int masteredCount) {
    if (targetWordCount <= 0 || dailyNewQuota <= 0) return 0;
    final remaining = (targetWordCount - masteredCount)
        .clamp(0, targetWordCount)
        .toInt();
    if (remaining <= 0) {
      return 0;
    }
    final days = remainingDays(now);
    if (days <= 0) {
      return remaining; // 已到期仍未完成：全部积压到「今天」。
    }
    final perDay = (remaining / days).ceil();
    // 不超过用户设定的每日新词配额。
    return perDay > dailyNewQuota ? dailyNewQuota : perDay;
  }

  /// 目标完成度 0.0-1.0。
  double completionRatio(int masteredCount) {
    if (targetWordCount <= 0) {
      return 0;
    }
    return (masteredCount / targetWordCount).clamp(0.0, 1.0);
  }

  /// 按当前节奏能否在期限内完成（每日新词目标不超配额即视为可达成）。
  bool isAchievable(DateTime now, int masteredCount) {
    if (!isValid) {
      return false;
    }
    final days = remainingDays(now);
    if (days <= 0) {
      return masteredCount >= targetWordCount;
    }
    final remaining = targetWordCount - masteredCount;
    if (remaining <= 0) {
      return true;
    }
    if (dailyNewQuota <= 0) {
      return false; // 不安排新词则无法推进剩余目标。
    }
    return (remaining / days).ceil() <= dailyNewQuota;
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'targetWordCount': targetWordCount,
      'deadline': deadline.toIso8601String(),
      'createdAt': createdAt.toIso8601String(),
      'dailyNewQuota': dailyNewQuota,
      'dailyReviewLimit': dailyReviewLimit,
      'scopeWordbookId': scopeWordbookId,
    };
  }

  factory LearningGoal.fromMap(Map<String, Object?> map) {
    int readInt(Object? raw, int fallback) {
      return switch (raw) {
        int() => raw,
        num() => raw.toInt(),
        _ => int.tryParse('${raw ?? ''}') ?? fallback,
      };
    }

    return LearningGoal(
      targetWordCount: readInt(map['targetWordCount'], 0),
      deadline:
          DateTime.tryParse('${map['deadline'] ?? ''}') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      createdAt:
          DateTime.tryParse('${map['createdAt'] ?? ''}') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      dailyNewQuota: readInt(map['dailyNewQuota'], 10),
      dailyReviewLimit: readInt(map['dailyReviewLimit'], 100),
      scopeWordbookId: switch (map['scopeWordbookId']) {
        int() => map['scopeWordbookId'] as int,
        num() => (map['scopeWordbookId'] as num).toInt(),
        _ => null,
      },
    );
  }
}

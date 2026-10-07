/// 错因本地规则建议：基于既有弱因标签历史的只读分析。
///
/// [风险] 本引擎只输出「建议 + 依据」，不写入任何状态、不自动判题、
/// 不修改调度。建议必须由用户采纳或忽略（PLAN_453：错因从手工标签
/// 扩展为本地规则建议，用户可采纳或忽略）。
library;

/// 一条错因建议。
class WeakReasonAdvice {
  const WeakReasonAdvice({
    required this.kind,
    required this.reasonId,
    required this.evidence,
    required this.priority,
  });

  /// 建议类别标识（稳定 id，供 UI 选择 catalog key）。
  final WeakReasonAdviceKind kind;

  /// 相关弱因 id（如 meaning/spelling）；与类别无关时为空串。
  final String reasonId;

  /// 产生该建议的依据（数据摘要，非用户可见整句）。
  final String evidence;

  /// 排序优先级：数值越小越靠前。
  final int priority;
}

enum WeakReasonAdviceKind {
  /// 某一弱因高度集中：建议主攻该弱因。
  focusReason,

  /// 连续多次错误：建议降低每日新词量。
  reduceNewWords,

  /// 弱因分散无主导：建议 mixed 题型均衡练习。
  spreadPractice,
}

abstract class WeakReasonAdvisor {
  /// 对单个词的弱因历史给出建议（按优先级排序）。
  ///
  /// - [weakReasonCounts]：弱因 id → 历史次数。
  /// - [consecutiveFailures]：该词最近连续错误次数（无则为 0）。
  List<WeakReasonAdvice> adviseForWord({
    required Map<String, int> weakReasonCounts,
    int consecutiveFailures = 0,
  });

  /// 对整体弱因分布给出学习策略建议（报告页用）。
  List<WeakReasonAdvice> adviseForOverall({
    required Map<String, int> overallWeakReasonCounts,
    int reviewedToday = 0,
    int newWordsToday = 0,
  });
}

class LocalWeakReasonAdvisor implements WeakReasonAdvisor {
  const LocalWeakReasonAdvisor();

  /// 某弱因占比达到该阈值且次数达标 → 建议主攻。
  static const double _dominantRatio = 0.6;
  static const int _dominantMinCount = 2;

  /// 连续错误达到该阈值 → 建议降低新词量。
  static const int _consecutiveFailureThreshold = 2;

  @override
  List<WeakReasonAdvice> adviseForWord({
    required Map<String, int> weakReasonCounts,
    int consecutiveFailures = 0,
  }) {
    final advice = <WeakReasonAdvice>[];
    final total = weakReasonCounts.values.fold<int>(
      0,
      (sum, count) => sum + (count > 0 ? count : 0),
    );

    if (total > 0) {
      final dominant = _dominantReason(weakReasonCounts, total);
      if (dominant != null) {
        advice.add(
          WeakReasonAdvice(
            kind: WeakReasonAdviceKind.focusReason,
            reasonId: dominant.key,
            evidence: 'reason=${dominant.key} count=${dominant.value}/$total',
            priority: 0,
          ),
        );
      }
    }

    if (consecutiveFailures >= _consecutiveFailureThreshold) {
      advice.add(
        WeakReasonAdvice(
          kind: WeakReasonAdviceKind.reduceNewWords,
          reasonId: '',
          evidence: 'consecutiveFailures=$consecutiveFailures',
          priority: 1,
        ),
      );
    }

    advice.sort((left, right) => left.priority.compareTo(right.priority));
    return List<WeakReasonAdvice>.unmodifiable(advice);
  }

  @override
  List<WeakReasonAdvice> adviseForOverall({
    required Map<String, int> overallWeakReasonCounts,
    int reviewedToday = 0,
    int newWordsToday = 0,
  }) {
    final advice = <WeakReasonAdvice>[];
    final total = overallWeakReasonCounts.values.fold<int>(
      0,
      (sum, count) => sum + (count > 0 ? count : 0),
    );
    if (total <= 0) {
      return const <WeakReasonAdvice>[];
    }

    final dominant = _dominantReason(overallWeakReasonCounts, total);
    if (dominant != null) {
      advice.add(
        WeakReasonAdvice(
          kind: WeakReasonAdviceKind.focusReason,
          reasonId: dominant.key,
          evidence: 'reason=${dominant.key} count=${dominant.value}/$total',
          priority: 0,
        ),
      );
    } else if (overallWeakReasonCounts.length >= 3) {
      // 弱因分散（≥3 类且无主导）：建议均衡 mixed 练习。
      advice.add(
        WeakReasonAdvice(
          kind: WeakReasonAdviceKind.spreadPractice,
          reasonId: '',
          evidence: 'distinctReasons=${overallWeakReasonCounts.length}',
          priority: 1,
        ),
      );
    }

    advice.sort((left, right) => left.priority.compareTo(right.priority));
    return List<WeakReasonAdvice>.unmodifiable(advice);
  }

  MapEntry<String, int>? _dominantReason(Map<String, int> counts, int total) {
    MapEntry<String, int>? dominant;
    for (final entry in counts.entries) {
      if (entry.value <= 0) {
        continue;
      }
      if (dominant == null || entry.value > dominant.value) {
        dominant = entry;
      }
    }
    if (dominant == null) {
      return null;
    }
    if (dominant.value < _dominantMinCount) {
      return null;
    }
    if (dominant.value / total < _dominantRatio) {
      return null;
    }
    return dominant;
  }
}

/// 学习调度器：在既有 SM-2 数据（`WordMemoryProgress`）之上做只读调度。
///
/// [风险] 本接口不修改 SM-2 算法与记录语义，只回答「今天该练什么、
/// 练多少、按什么顺序」。到期/恢复判定复用 `MemoryLaneSelector` 的
/// 公开语义（tracked / timesCorrect / consecutiveCorrect / nextReview），
/// 保证调度结果与现有词道看板一致。
library;

import '../../models/indexed_word_entries.dart';

import '../../models/word_entry.dart';
import '../../models/word_memory_progress.dart';

/// 调度输出：一份可执行的当日队列与统计。
class LearningSchedule {
  const LearningSchedule({
    required this.dueEntries,
    required this.newEntries,
    required this.overflowCount,
    required this.dueNext7Days,
  });

  /// 到期/逾期且被每日上限保留的复习队列（按最逾期优先）。
  final List<WordEntry> dueEntries;

  /// 按新词配额选出的新词队列（保持词库原顺序）。
  final List<WordEntry> newEntries;

  /// 因每日上限被推迟到后续天的到期词数量。
  final int overflowCount;

  /// 未来 7 天（含今天）每天到期的词数；索引 0 = 今天。
  /// 调用方明确禁用预测时为空；默认仍返回完整七日预测。
  final List<int> dueNext7Days;

  List<WordEntry> get queue => <WordEntry>[...dueEntries, ...newEntries];

  bool get isEmpty => dueEntries.isEmpty && newEntries.isEmpty;
}

abstract class LearningScheduler {
  /// 为给定范围生成当日队列。
  ///
  /// - [progressByWordId]：词 id → SM-2 进度（只读）。
  /// - [dailyReviewLimit]：每日到期复习上限；<= 0 表示不设限。
  /// - [newWordQuota]：每日新词配额；<= 0 表示不引入新词。
  /// - [includeDueEntries]：false时只统计到期数并全部计入overflow，不读复习词条。
  /// - [includeDueForecast]：只需要今日队列时可跳过七日预测遍历。
  /// - [now]：可注入时间，便于测试与跨日边界复现。
  LearningSchedule buildDailySchedule({
    required Iterable<WordEntry> scope,
    required Map<int, WordMemoryProgress> progressByWordId,
    int dailyReviewLimit = 0,
    int newWordQuota = 0,
    bool includeDueForecast = true,
    bool includeDueEntries = true,
    DateTime? now,
  });

  /// 计算未来 [days] 天每天的到期词数（含今天，索引 0 = 今天）。
  List<int> countDuePerDay({
    required Iterable<WordEntry> scope,
    required Map<int, WordMemoryProgress> progressByWordId,
    int days = 7,
    DateTime? now,
  });
}

class Sm2LearningScheduler implements LearningScheduler {
  const Sm2LearningScheduler();

  @override
  LearningSchedule buildDailySchedule({
    required Iterable<WordEntry> scope,
    required Map<int, WordMemoryProgress> progressByWordId,
    int dailyReviewLimit = 0,
    int newWordQuota = 0,
    bool includeDueForecast = true,
    bool includeDueEntries = true,
    DateTime? now,
  }) {
    final referenceTime = now ?? DateTime.now();
    final due = <WordEntry>[];
    final fresh = <WordEntry>[];
    var dueCount = 0;

    if (scope is IndexedWordEntries) {
      final dueIndices = <int>[];
      for (var index = 0; index < scope.length; index++) {
        final id = scope.orderedIds[index];
        final progress = id <= 0 ? null : progressByWordId[id];
        if (progress == null || !progress.isTracked) {
          if (fresh.length < newWordQuota) fresh.add(scope[index]);
        } else if (_isDue(progress, referenceTime)) {
          dueCount++;
          if (includeDueEntries) dueIndices.add(index);
        }
      }
      due.addAll(
        _indexedDueEntries(
          scope,
          dueIndices,
          progressByWordId,
          dailyReviewLimit,
        ),
      );
    } else {
      for (final entry in scope) {
        final progress = _progressFor(entry, progressByWordId);
        if (progress == null || !progress.isTracked) {
          if (fresh.length < newWordQuota) {
            fresh.add(entry);
          }
          continue;
        }
        if (_isDue(progress, referenceTime)) {
          dueCount++;
          if (includeDueEntries) due.add(entry);
        }
      }
    }

    if (scope is! IndexedWordEntries) {
      // Null review first, then review instant and lowercase headword.
      due.sort((left, right) {
        final leftProgress = progressByWordId[left.id]!;
        final rightProgress = progressByWordId[right.id]!;
        final leftReview = leftProgress.nextReview;
        final rightReview = rightProgress.nextReview;
        if (leftReview == null && rightReview == null) {
          return left.word.toLowerCase().compareTo(right.word.toLowerCase());
        }
        if (leftReview == null) return -1;
        if (rightReview == null) return 1;
        final order = leftReview.compareTo(rightReview);
        if (order != 0) return order;
        return left.word.toLowerCase().compareTo(right.word.toLowerCase());
      });
    }

    final limited = dailyReviewLimit > 0 && dueCount > dailyReviewLimit;
    final dueKept = limited ? due.take(dailyReviewLimit) : due;
    final overflow = !includeDueEntries
        ? dueCount
        : limited
        ? dueCount - dailyReviewLimit
        : 0;

    return LearningSchedule(
      dueEntries: List<WordEntry>.unmodifiable(dueKept),
      newEntries: List<WordEntry>.unmodifiable(fresh),
      overflowCount: overflow,
      dueNext7Days: includeDueForecast
          ? countDuePerDay(
              scope: scope,
              progressByWordId: progressByWordId,
              days: 7,
              now: referenceTime,
            )
          : const <int>[],
    );
  }

  List<WordEntry> _indexedDueEntries(
    IndexedWordEntries scope,
    List<int> indices,
    Map<int, WordMemoryProgress> progress,
    int limit,
  ) {
    int? review(int index) =>
        progress[scope.orderedIds[index]]!.nextReview?.microsecondsSinceEpoch;
    final dateCounts = <int?, int>{};
    for (final index in indices) {
      final date = review(index);
      dateCounts[date] = (dateCounts[date] ?? 0) + 1;
    }
    // Read tied headwords in source order, not random sort-comparator order.
    // Keep only scalar strings; the source still owns its bounded row cache.
    final tiedIndices = [
      for (final index in indices)
        if (dateCounts[review(index)]! > 1) index,
    ];
    final labels = scope.headwordsAt(tiedIndices);
    final headwords = <int, String>{
      for (var i = 0; i < tiedIndices.length; i++)
        tiedIndices[i]: labels[i].toLowerCase(),
    };
    indices.sort((left, right) {
      final a = review(left);
      final b = review(right);
      if (a == null && b != null) return -1;
      if (a != null && b == null) return 1;
      final order = a == null ? 0 : a.compareTo(b!);
      if (order != 0) return order;
      if (left == right) return 0;
      return headwords[left]!.compareTo(headwords[right]!);
    });
    final kept = limit > 0 ? indices.take(limit) : indices;
    return [for (final index in kept) scope[index]];
  }

  @override
  List<int> countDuePerDay({
    required Iterable<WordEntry> scope,
    required Map<int, WordMemoryProgress> progressByWordId,
    int days = 7,
    DateTime? now,
  }) {
    final referenceTime = (now ?? DateTime.now()).toLocal();
    // Convert stored UTC instants before extracting the user's calendar date.
    // Calendar-day arithmetic must not lose a day across DST transitions.
    final dayStart = DateTime.utc(
      referenceTime.year,
      referenceTime.month,
      referenceTime.day,
    );
    final counts = List<int>.filled(days < 1 ? 1 : days, 0);
    final ids = scope is IndexedWordEntries
        ? scope.orderedIds
        : scope.map((entry) => entry.id);
    for (final id in ids) {
      final progress = id == null || id <= 0 ? null : progressByWordId[id];
      if (progress == null || !progress.isTracked) {
        continue;
      }
      final nextReview = progress.nextReview?.toLocal();
      if (_isDue(progress, referenceTime)) {
        // 恢复词即使保留了未来复习日期，也必须与当日队列一致。
        counts[0] += 1;
        continue;
      }
      final reviewDay = DateTime.utc(
        nextReview!.year,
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

  WordMemoryProgress? _progressFor(
    WordEntry entry,
    Map<int, WordMemoryProgress> progressByWordId,
  ) {
    final wordId = entry.id;
    if (wordId == null || wordId <= 0) {
      return null;
    }
    return progressByWordId[wordId];
  }

  bool _isDue(WordMemoryProgress progress, DateTime now) {
    // 与 MemoryLaneSelector._isRecovery 的到期语义对齐：
    // 曾答对且连续正确 > 0 的词，nextReview 已过即到期；
    // 从未答对或连败的词始终视为到期（需要恢复）。
    if (progress.timesCorrect <= 0) {
      return true;
    }
    if (progress.consecutiveCorrect <= 0) {
      return true;
    }
    final nextReview = progress.nextReview;
    if (nextReview == null) {
      return true;
    }
    return !nextReview.isAfter(now);
  }
}

// Frozen PLAN_527 (a006f4d) behavior oracle for randomized parity checks.
// Test-only: preserve this eager implementation rather than calling the new path.
import 'dart:math' as math;
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan.dart';

LearningTodayPlan referenceTodayPlan({
  required int wordbookId,
  required List<WordEntry> scope,
  required Map<int, WordMemoryProgress> progress,
  required Map<int, int> todayAnswerCounts,
  required DateTime now,
  required int revision,
  LearningGoal? goal,
}) {
  final unique = <int, WordEntry>{
    for (final entry in scope)
      if (entry.id != null && entry.id! > 0) entry.id!: entry,
  };
  var newCompleted = 0;
  var reviewCompleted = 0;
  final completedIds = <int>{};
  for (final id in unique.keys) {
    final count = todayAnswerCounts[id] ?? 0;
    final lastPlayed = progress[id]?.lastPlayed?.toLocal();
    final legacyCompleted =
        lastPlayed != null &&
        lastPlayed.year == now.year &&
        lastPlayed.month == now.month &&
        lastPlayed.day == now.day &&
        (progress[id]?.isTracked ?? false);
    if (count <= 0 && !legacyCompleted) continue;
    completedIds.add(id);
    final total = progress[id]?.timesPlayed ?? 0;
    if (count > 0 && total > 0 && total <= count) {
      newCompleted++;
    } else {
      reviewCompleted++;
    }
  }
  final mismatch =
      goal?.scopeWordbookId != null && goal!.scopeWordbookId != wordbookId;
  final newQuota = math.max(0, (goal?.dailyNewQuota ?? 10) - newCompleted);
  final limit = goal?.dailyReviewLimit ?? 100;
  final remaining = math.max(0, limit - reviewCompleted);
  final schedule = const _ReferenceSm2Scheduler().buildDailySchedule(
    scope: mismatch
        ? []
        : unique.values
              .where((entry) => !completedIds.contains(entry.id))
              .toList(growable: false),
    progressByWordId: progress,
    // Scheduler's zero means unlimited; handle exhausted quotas below.
    dailyReviewLimit: remaining,
    newWordQuota: newQuota,
    now: now,
  );
  final exhausted = limit > 0 && remaining == 0;
  return LearningTodayPlan(
    wordbookId: wordbookId,
    generatedAt: now,
    revision: revision,
    newCompleted: newCompleted,
    reviewCompleted: reviewCompleted,
    overflowCount:
        schedule.overflowCount + (exhausted ? schedule.dueEntries.length : 0),
    due: exhausted ? [] : schedule.dueEntries,
    fresh: schedule.newEntries,
    goalScopeMismatch: mismatch,
  );
}

/// 调度输出：一份可执行的当日队列与统计。
class _ReferenceSchedule {
  const _ReferenceSchedule({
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
  final List<int> dueNext7Days;

  List<WordEntry> get queue => <WordEntry>[...dueEntries, ...newEntries];

  bool get isEmpty => dueEntries.isEmpty && newEntries.isEmpty;
}

abstract class _ReferenceScheduler {
  /// 为给定范围生成当日队列。
  ///
  /// - [progressByWordId]：词 id → SM-2 进度（只读）。
  /// - [dailyReviewLimit]：每日到期复习上限；<= 0 表示不设限。
  /// - [newWordQuota]：每日新词配额；<= 0 表示不引入新词。
  /// - [now]：可注入时间，便于测试与跨日边界复现。
  _ReferenceSchedule buildDailySchedule({
    required List<WordEntry> scope,
    required Map<int, WordMemoryProgress> progressByWordId,
    int dailyReviewLimit = 0,
    int newWordQuota = 0,
    DateTime? now,
  });

  /// 计算未来 [days] 天每天的到期词数（含今天，索引 0 = 今天）。
  List<int> countDuePerDay({
    required List<WordEntry> scope,
    required Map<int, WordMemoryProgress> progressByWordId,
    int days = 7,
    DateTime? now,
  });
}

class _ReferenceSm2Scheduler implements _ReferenceScheduler {
  const _ReferenceSm2Scheduler();

  @override
  _ReferenceSchedule buildDailySchedule({
    required List<WordEntry> scope,
    required Map<int, WordMemoryProgress> progressByWordId,
    int dailyReviewLimit = 0,
    int newWordQuota = 0,
    DateTime? now,
  }) {
    final referenceTime = now ?? DateTime.now();
    final due = <WordEntry>[];
    final fresh = <WordEntry>[];

    for (final entry in scope) {
      final progress = _progressFor(entry, progressByWordId);
      if (progress == null || !progress.isTracked) {
        if (newWordQuota > 0) {
          fresh.add(entry);
        }
        continue;
      }
      if (_isDue(progress, referenceTime)) {
        due.add(entry);
      }
    }

    // 最逾期优先；从未到期的按 lastPlayed 升序，保持确定性。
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

    final limited = dailyReviewLimit > 0 && due.length > dailyReviewLimit;
    final dueKept = limited
        ? due.sublist(0, dailyReviewLimit)
        : List<WordEntry>.unmodifiable(due);
    final overflow = limited ? due.length - dailyReviewLimit : 0;

    final newKept = newWordQuota > 0 && fresh.length > newWordQuota
        ? fresh.sublist(0, newWordQuota)
        : List<WordEntry>.unmodifiable(fresh);

    return _ReferenceSchedule(
      dueEntries: List<WordEntry>.unmodifiable(dueKept),
      newEntries: List<WordEntry>.unmodifiable(newKept),
      overflowCount: overflow,
      dueNext7Days: countDuePerDay(
        scope: scope,
        progressByWordId: progressByWordId,
        days: 7,
        now: referenceTime,
      ),
    );
  }

  @override
  List<int> countDuePerDay({
    required List<WordEntry> scope,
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
    for (final entry in scope) {
      final progress = _progressFor(entry, progressByWordId);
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

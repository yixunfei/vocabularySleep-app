import 'dart:math' as math;

import '../../models/indexed_word_entries.dart';

import '../../models/learning_goal.dart';
import '../../models/word_entry.dart';
import '../../models/word_memory_progress.dart';
import 'learning_scheduler.dart';

/// One immutable preview is also the launch payload. Search filters never enter
/// this contract; quotas count unique committed words, not question positions.
class LearningTodayPlan {
  LearningTodayPlan({
    required this.wordbookId,
    required this.generatedAt,
    required this.revision,
    this.scopeRevision,
    required this.newCompleted,
    required this.reviewCompleted,
    required this.overflowCount,
    required List<WordEntry> due,
    required List<WordEntry> fresh,
    required this.goalScopeMismatch,
  }) : due = List.unmodifiable(due),
       fresh = List.unmodifiable(fresh),
       queue = List.unmodifiable([...due, ...fresh]);

  final int wordbookId;
  final DateTime generatedAt;
  final int revision;
  final int? scopeRevision;
  final int newCompleted;
  final int reviewCompleted;
  final int overflowCount;
  final bool goalScopeMismatch;
  final List<WordEntry> due;
  final List<WordEntry> fresh;
  final List<WordEntry> queue;
}

LearningTodayPlan buildLearningTodayPlan({
  required int wordbookId,
  required List<WordEntry> scope,
  required Map<int, WordMemoryProgress> progress,
  required Map<int, int> todayAnswerCounts,
  required DateTime now,
  required int revision,
  int? scopeRevision,
  LearningGoal? goal,
}) {
  final ids = scope is IndexedWordEntries
      ? scope.orderedIds
      : scope.map((entry) => entry.id).toList(growable: false);
  final unique = <int, int>{
    for (var index = 0; index < ids.length; index++)
      if (ids[index] != null && ids[index]! > 0) ids[index]!: index,
  };
  var newCompleted = 0;
  var reviewCompleted = 0;
  final completedIds = <int>{};
  // Most large books have far fewer progress/event IDs than unstudied words.
  // Dense inputs keep the original scope walk; neither path retains a cache.
  final sparse =
      progress.length + todayAnswerCounts.length < unique.length ~/ 2;
  final candidates = sparse
      ? todayAnswerCounts.keys.followedBy(progress.keys)
      : unique.keys;
  for (final id in candidates) {
    if (sparse && (!unique.containsKey(id) || completedIds.contains(id))) {
      continue;
    }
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
  final exhausted = limit > 0 && remaining == 0;
  final schedule = const Sm2LearningScheduler().buildDailySchedule(
    scope: IndexedWordEntries(
      orderedIds: mismatch
          ? []
          : unique.keys.where((id) => !completedIds.contains(id)).toList(),
      initialEntries: const [],
      loadIds: (pageIds) => [for (final id in pageIds) scope[unique[id]!]],
      loadHeadwords: (pageIds) => scope is IndexedWordEntries
          ? scope.headwordsAt([for (final id in pageIds) unique[id]!])
          : [for (final id in pageIds) scope[unique[id]!].word],
    ),
    progressByWordId: progress,
    // Zero still means unlimited; exhausted goals request counts only.
    dailyReviewLimit: remaining,
    newWordQuota: newQuota,
    includeDueForecast: false,
    includeDueEntries: !exhausted,
    now: now,
  );
  return LearningTodayPlan(
    wordbookId: wordbookId,
    generatedAt: now,
    revision: revision,
    scopeRevision: scopeRevision,
    newCompleted: newCompleted,
    reviewCompleted: reviewCompleted,
    overflowCount: schedule.overflowCount,
    due: schedule.dueEntries,
    fresh: schedule.newEntries,
    goalScopeMismatch: mismatch,
  );
}

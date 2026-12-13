import 'package:flutter/foundation.dart';

import '../../models/learning_today_plan_request.dart';
import '../../models/word_entry.dart';
import 'learning_today_plan.dart';

typedef _MemoryInput = ({
  LearningTodayPlanRequest request,
  List<WordEntry> scope,
  Map<int, int> counts,
});

/// Explicit memory-store path, never a fallback for a failed file read.
/// Native compute uses an isolate; Web compute runs on the browser event loop.
Future<LearningTodayPlan> runLearningTodayPlanFromMemory({
  required LearningTodayPlanRequest request,
  required List<WordEntry> scope,
  required Map<int, int> committedCounts,
}) {
  final counts = Map<int, int>.of(committedCounts);
  for (final entry in request.pendingAnswerCounts.entries) {
    counts.update(
      entry.key,
      (value) => value + entry.value,
      ifAbsent: () => entry.value,
    );
  }
  return compute(_build, (
    request: request,
    scope: List<WordEntry>.unmodifiable(scope),
    counts: Map<int, int>.unmodifiable(counts),
  ));
}

LearningTodayPlan _build(_MemoryInput input) => buildLearningTodayPlan(
  wordbookId: input.request.wordbookId,
  scope: input.scope,
  progress: input.request.progress,
  todayAnswerCounts: input.counts,
  now: input.request.now,
  revision: input.request.revision,
  scopeRevision: input.request.scopeRevision,
  goal: input.request.goal,
);

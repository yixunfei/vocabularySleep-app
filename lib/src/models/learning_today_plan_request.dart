import 'learning_goal.dart';
import 'word_memory_progress.dart';

/// Scalar snapshot only; never send an indexed view's database closures.
final class LearningTodayPlanRequest {
  LearningTodayPlanRequest({
    required this.databasePath,
    required this.wordbookId,
    required List<int> orderedIds,
    required Map<int, WordMemoryProgress> progress,
    required Map<int, int> pendingAnswerCounts,
    required this.now,
    required this.revision,
    this.scopeRevision,
    this.goal,
  }) : orderedIds = List.unmodifiable(orderedIds),
       progress = Map.unmodifiable(progress),
       pendingAnswerCounts = Map.unmodifiable(pendingAnswerCounts);

  final String databasePath;
  final int wordbookId;
  final List<int> orderedIds;
  final Map<int, WordMemoryProgress> progress;
  final Map<int, int> pendingAnswerCounts;
  final DateTime now;
  final int revision;
  final int? scopeRevision;
  final LearningGoal? goal;
}

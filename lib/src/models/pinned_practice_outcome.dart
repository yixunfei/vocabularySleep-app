import 'dart:convert';
import 'practice_pinned_recovery_checkpoint.dart';

enum PinnedPracticeSubset { all, remembered, reinforce }

/// Small result metadata. Content and selected question positions stay paged.
class PinnedPracticeOutcome {
  PinnedPracticeOutcome(this.checkpoint, Map data)
    : uniqueCount = data['unique'] as int,
      rememberedCount = data['remembered'] as int,
      reinforceCount = data['reinforce'] as int,
      objectiveAnswered = data['objectiveAnswered'] as int,
      objectiveCorrect = data['objectiveCorrect'] as int,
      qualityCounts = Map.unmodifiable(
        (data['qualities'] as Map).cast<String, int>(),
      ),
      reasonCounts = Map.unmodifiable(
        (data['reasons'] as Map).cast<String, int>(),
      ) {
    if (uniqueCount < 0 ||
        uniqueCount > attempts ||
        rememberedCount < 0 ||
        rememberedCount > uniqueCount ||
        reinforceCount < 0 ||
        reinforceCount > uniqueCount ||
        objectiveCorrect < 0 ||
        objectiveAnswered < objectiveCorrect ||
        objectiveAnswered > attempts ||
        qualityCounts.length != 4 ||
        !['again', 'hard', 'good', 'easy'].every(qualityCounts.containsKey) ||
        qualityCounts.values.any((count) => count < 0) ||
        qualityCounts.values.fold(0, (a, b) => a + b) != attempts ||
        qualityCounts['again'] != attempts - checkpoint.remembered ||
        reasonCounts.length > 256 ||
        reasonCounts.values.any((count) => count < 1 || count > uniqueCount) ||
        utf8.encode(jsonEncode(data)).length > 65536) {
      throw const FormatException('Invalid or oversized pinned outcome');
    }
  }
  final PracticePinnedRecoveryCheckpoint checkpoint;
  final int uniqueCount, rememberedCount, reinforceCount;
  final int objectiveAnswered, objectiveCorrect;
  final Map<String, int> qualityCounts, reasonCounts;
  int get attempts => checkpoint.cursor;
  Map<String, Object?> toJson() => {
    'unique': uniqueCount,
    'remembered': rememberedCount,
    'reinforce': reinforceCount,
    'objectiveAnswered': objectiveAnswered,
    'objectiveCorrect': objectiveCorrect,
    'qualities': qualityCounts,
    'reasons': reasonCounts,
  };
}

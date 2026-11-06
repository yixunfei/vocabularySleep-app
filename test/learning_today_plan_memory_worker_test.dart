import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/learning_today_plan_request.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan_memory_worker.dart';

void main() {
  test(
    'explicit memory worker freezes inputs without opening a file',
    () async {
      final now = DateTime(2026, 11, 6, 12);
      final scope = [
        const WordEntry(wordbookId: 1, word: 'temporary'),
        const WordEntry(id: 1, wordbookId: 1, word: 'one'),
        const WordEntry(id: 2, wordbookId: 1, word: 'two'),
        const WordEntry(id: 2, wordbookId: 1, word: 'two'),
        const WordEntry(id: 3, wordbookId: 1, word: 'three'),
      ];
      final counts = {1: 1};
      final request = LearningTodayPlanRequest(
        databasePath: 'memory-only-no-file',
        wordbookId: 1,
        orderedIds: [1, 2, 2, 3],
        progress: {1: const WordMemoryProgress(wordId: 1, timesPlayed: 2)},
        pendingAnswerCounts: {1: 1},
        now: now,
        revision: 4,
      );
      final future = runLearningTodayPlanFromMemory(
        request: request,
        scope: scope,
        committedCounts: counts,
      );
      scope.clear();
      counts.clear();
      final result = await future;
      expect(result.queue.map((w) => w.id), [2, 3]);
      expect(result.newCompleted, 1);
      expect(result.reviewCompleted, 0);
      expect(result.revision, 4);
      expect(result.generatedAt, now);
    },
  );
}

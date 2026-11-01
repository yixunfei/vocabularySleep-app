import 'package:flutter_test/flutter_test.dart';

import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_scheduler.dart';

WordEntry _word(int id) => WordEntry(id: id, wordbookId: 1, word: 'word_$id');

WordMemoryProgress _progress({
  required int wordId,
  int timesPlayed = 1,
  int timesCorrect = 1,
  int consecutiveCorrect = 1,
  DateTime? nextReview,
}) {
  return WordMemoryProgress(
    wordId: wordId,
    timesPlayed: timesPlayed,
    timesCorrect: timesCorrect,
    consecutiveCorrect: consecutiveCorrect,
    nextReview: nextReview,
  );
}

void main() {
  test('UTC storage and local dates share the same calendar-day buckets', () {
    for (final hour in [0, 23]) {
      final localNow = DateTime(2026, 11, 2, hour, 30);
      final localReview = DateTime(2026, 11, 8, hour, 30);
      for (final reference in [localNow, localNow.toUtc()]) {
        final counts = const Sm2LearningScheduler().countDuePerDay(
          scope: [_word(1)],
          progressByWordId: {
            1: _progress(wordId: 1, nextReview: localReview.toUtc()),
          },
          now: reference,
        );
        expect(counts, [
          0,
          0,
          0,
          0,
          0,
          0,
          1,
        ], reason: 'local hour $hour, UTC reference ${reference.isUtc}');
      }
    }
  });

  test('recovery words with future review dates count as due today', () {
    final now = DateTime(2026, 10, 30, 12);
    final schedule = const Sm2LearningScheduler().buildDailySchedule(
      scope: [_word(1), _word(2)],
      progressByWordId: {
        1: _progress(
          wordId: 1,
          consecutiveCorrect: 0,
          nextReview: now.add(const Duration(days: 2)),
        ),
        2: _progress(
          wordId: 2,
          timesCorrect: 0,
          nextReview: now.add(const Duration(days: 3)),
        ),
      },
      now: now,
    );
    expect(schedule.dueEntries, hasLength(2));
    expect(schedule.dueNext7Days, [2, 0, 0, 0, 0, 0, 0]);
  });

  final now = DateTime(2026, 10, 7, 12);

  group('Sm2LearningScheduler.buildDailySchedule', () {
    test('separates due, fresh and not-yet-due words', () {
      final scope = <WordEntry>[_word(1), _word(2), _word(3), _word(4)];
      final progress = <int, WordMemoryProgress>{
        // 逾期：到期。
        1: _progress(
          wordId: 1,
          nextReview: now.subtract(const Duration(days: 2)),
        ),
        // 未到期：不进队列。
        2: _progress(wordId: 2, nextReview: now.add(const Duration(days: 3))),
        // 连败：视为到期（需要恢复）。
        3: _progress(wordId: 3, consecutiveCorrect: 0),
        // id 4 无进度：新词。
      };

      final schedule = const Sm2LearningScheduler().buildDailySchedule(
        scope: scope,
        progressByWordId: progress,
        newWordQuota: 10,
        now: now,
      );

      // 连败（无 nextReview）视为最需要恢复，排在最前；逾期词按时间升序随后。
      expect(schedule.dueEntries.map((entry) => entry.id), <int>[3, 1]);
      expect(schedule.newEntries.map((entry) => entry.id), <int>[4]);
      expect(schedule.overflowCount, 0);
    });

    test('orders due entries by most overdue first', () {
      final scope = <WordEntry>[_word(1), _word(2), _word(3)];
      final progress = <int, WordMemoryProgress>{
        1: _progress(
          wordId: 1,
          nextReview: now.subtract(const Duration(days: 1)),
        ),
        2: _progress(
          wordId: 2,
          nextReview: now.subtract(const Duration(days: 5)),
        ),
        3: _progress(
          wordId: 3,
          nextReview: now.subtract(const Duration(hours: 1)),
        ),
      };

      final schedule = const Sm2LearningScheduler().buildDailySchedule(
        scope: scope,
        progressByWordId: progress,
        now: now,
      );

      expect(schedule.dueEntries.map((entry) => entry.id), <int>[2, 1, 3]);
    });

    test('daily review limit defers overflow deterministically', () {
      final scope = <WordEntry>[_word(1), _word(2), _word(3)];
      final progress = <int, WordMemoryProgress>{
        1: _progress(
          wordId: 1,
          nextReview: now.subtract(const Duration(days: 3)),
        ),
        2: _progress(
          wordId: 2,
          nextReview: now.subtract(const Duration(days: 2)),
        ),
        3: _progress(
          wordId: 3,
          nextReview: now.subtract(const Duration(days: 1)),
        ),
      };

      final schedule = const Sm2LearningScheduler().buildDailySchedule(
        scope: scope,
        progressByWordId: progress,
        dailyReviewLimit: 2,
        now: now,
      );

      expect(schedule.dueEntries.map((entry) => entry.id), <int>[1, 2]);
      expect(schedule.overflowCount, 1);
    });

    test('new word quota caps fresh entries in scope order', () {
      final scope = <WordEntry>[_word(1), _word(2), _word(3)];

      final schedule = const Sm2LearningScheduler().buildDailySchedule(
        scope: scope,
        progressByWordId: const <int, WordMemoryProgress>{},
        newWordQuota: 2,
        now: now,
      );

      expect(schedule.newEntries.map((entry) => entry.id), <int>[1, 2]);
      expect(schedule.dueEntries, isEmpty);
    });

    test('zero quota and zero limit produce empty queue for fresh scope', () {
      final schedule = const Sm2LearningScheduler().buildDailySchedule(
        scope: <WordEntry>[_word(1)],
        progressByWordId: const <int, WordMemoryProgress>{},
        now: now,
      );

      expect(schedule.isEmpty, isTrue);
    });
  });

  group('Sm2LearningScheduler.countDuePerDay', () {
    test('bucketizes overdue, today, future days and untracked', () {
      final scope = <WordEntry>[
        _word(1),
        _word(2),
        _word(3),
        _word(4),
        _word(5),
      ];
      final progress = <int, WordMemoryProgress>{
        1: _progress(
          wordId: 1,
          nextReview: now.subtract(const Duration(days: 2)),
        ),
        2: _progress(wordId: 2, nextReview: now),
        3: _progress(wordId: 3, nextReview: now.add(const Duration(days: 2))),
        4: _progress(wordId: 4, nextReview: now.add(const Duration(days: 30))),
        // id 5 无进度：不计入。
      };

      final counts = const Sm2LearningScheduler().countDuePerDay(
        scope: scope,
        progressByWordId: progress,
        days: 7,
        now: now,
      );

      expect(counts.length, 7);
      expect(counts[0], 2); // 逾期 + 今天
      expect(counts[2], 1);
      expect(counts.sublist(3).every((count) => count == 0), isTrue);
    });

    test('tracked progress without nextReview counts as due today', () {
      final counts = const Sm2LearningScheduler().countDuePerDay(
        scope: <WordEntry>[_word(1)],
        progressByWordId: <int, WordMemoryProgress>{1: _progress(wordId: 1)},
        days: 7,
        now: now,
      );

      expect(counts[0], 1);
    });
  });
}

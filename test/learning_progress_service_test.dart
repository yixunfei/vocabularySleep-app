import 'package:flutter_test/flutter_test.dart';

import 'package:vocabulary_sleep_app/src/models/practice_session_record.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_progress_service.dart';

WordMemoryProgress _progress({
  required int wordId,
  String memoryState = 'learning',
  int timesPlayed = 1,
  DateTime? nextReview,
}) {
  return WordMemoryProgress(
    wordId: wordId,
    timesPlayed: timesPlayed,
    timesCorrect: 1,
    consecutiveCorrect: 1,
    memoryState: memoryState,
    nextReview: nextReview,
  );
}

PracticeSessionRecord _session(DateTime at, {int total = 10}) {
  return PracticeSessionRecord(
    title: 's',
    practicedAt: at,
    total: total,
    remembered: total,
  );
}

void main() {
  test('forecast buckets UTC reviews on local calendar dates', () {
    for (final hour in [0, 23]) {
      final now = DateTime(2026, 11, 2, hour, 30);
      final report = const DefaultLearningProgressService().buildReport(
        scopeWordIds: [1],
        progressByWordId: {
          1: _progress(
            wordId: 1,
            nextReview: DateTime(2026, 11, 8, hour, 30).toUtc(),
          ),
        },
        sessionHistory: [],
        now: now,
      );
      expect(report.dueNext7Days, [0, 0, 0, 0, 0, 0, 1]);
    }
  });

  test('recovery words are counted today despite a future review date', () {
    final now = DateTime(2026, 10, 30);
    final report = const DefaultLearningProgressService().buildReport(
      scopeWordIds: [1],
      progressByWordId: {
        1: WordMemoryProgress(
          wordId: 1,
          timesPlayed: 1,
          timesCorrect: 1,
          consecutiveCorrect: 0,
          nextReview: now.add(const Duration(days: 2)),
        ),
      },
      sessionHistory: [],
      now: now,
    );
    expect(report.dueNext7Days, [1, 0, 0, 0, 0, 0, 0]);
  });

  final now = DateTime(2026, 10, 7, 12); // 周三中午
  const service = DefaultLearningProgressService();

  group('lane distribution', () {
    test('bucketizes new/learning/familiar/mastered from memoryState', () {
      final report = service.buildReport(
        scopeWordIds: const [1, 2, 3, 4, 5],
        progressByWordId: <int, WordMemoryProgress>{
          1: _progress(wordId: 1, memoryState: 'learning'),
          2: _progress(wordId: 2, memoryState: 'familiar'),
          3: _progress(wordId: 3, memoryState: 'mastered'),
          4: _progress(wordId: 4, memoryState: 'learning'),
          // id 5 无进度 → new
        },
        sessionHistory: const [],
        now: now,
      );

      expect(report.laneDistribution.newCount, 1);
      expect(report.laneDistribution.learningCount, 2);
      expect(report.laneDistribution.familiarCount, 1);
      expect(report.laneDistribution.masteredCount, 1);
      expect(report.laneDistribution.trackedCount, 4);
      expect(report.laneDistribution.totalCount, 5);
      expect(report.masteredTowardGoal, 1);
    });

    test('untracked progress counts as new', () {
      final report = service.buildReport(
        scopeWordIds: const [1],
        progressByWordId: <int, WordMemoryProgress>{
          1: _progress(wordId: 1, timesPlayed: 0),
        },
        sessionHistory: const [],
        now: now,
      );
      expect(report.laneDistribution.newCount, 1);
    });
  });

  group('due counts', () {
    test('overdue and no-nextReview count as due today', () {
      final report = service.buildReport(
        scopeWordIds: const [1, 2, 3],
        progressByWordId: <int, WordMemoryProgress>{
          1: _progress(
            wordId: 1,
            nextReview: now.subtract(const Duration(days: 2)),
          ),
          2: _progress(wordId: 2), // 无 nextReview
          3: _progress(wordId: 3, nextReview: now.add(const Duration(days: 3))),
        },
        sessionHistory: const [],
        now: now,
      );

      expect(report.dueToday, 2);
      expect(report.dueNext7Days[0], 2);
      expect(report.dueNext7Days[3], 1);
    });
  });

  group('streak', () {
    test('counts consecutive days ending today', () {
      final report = service.buildReport(
        scopeWordIds: const [],
        progressByWordId: const {},
        sessionHistory: <PracticeSessionRecord>[
          _session(DateTime(2026, 10, 7, 8)),
          _session(DateTime(2026, 10, 6, 20)),
          _session(DateTime(2026, 10, 5, 9)),
          // 10/4 缺席：streak 在 10/5 处断开。
          _session(DateTime(2026, 10, 3, 9)),
        ],
        now: now,
      );
      expect(report.currentStreakDays, 3);
    });

    test('starts from yesterday when today has no session yet', () {
      final report = service.buildReport(
        scopeWordIds: const [],
        progressByWordId: const {},
        sessionHistory: <PracticeSessionRecord>[
          _session(DateTime(2026, 10, 6, 20)),
          _session(DateTime(2026, 10, 5, 9)),
        ],
        now: now,
      );
      expect(report.currentStreakDays, 2);
    });

    test('zero when neither today nor yesterday has a session', () {
      final report = service.buildReport(
        scopeWordIds: const [],
        progressByWordId: const {},
        sessionHistory: <PracticeSessionRecord>[
          _session(DateTime(2026, 10, 4, 9)),
        ],
        now: now,
      );
      expect(report.currentStreakDays, 0);
    });

    test('empty sessions do not count as learning days', () {
      final report = service.buildReport(
        scopeWordIds: const [],
        progressByWordId: const {},
        sessionHistory: <PracticeSessionRecord>[
          _session(DateTime(2026, 10, 7, 8), total: 0),
        ],
        now: now,
      );
      expect(report.currentStreakDays, 0);
    });
  });

  group('reviewed today', () {
    test('sums totals of same-day sessions only', () {
      final report = service.buildReport(
        scopeWordIds: const [],
        progressByWordId: const {},
        sessionHistory: <PracticeSessionRecord>[
          _session(DateTime(2026, 10, 7, 8), total: 12),
          _session(DateTime(2026, 10, 7, 18), total: 8),
          _session(DateTime(2026, 10, 6, 9), total: 30),
        ],
        now: now,
      );
      expect(report.reviewedToday, 20);
    });
  });
}

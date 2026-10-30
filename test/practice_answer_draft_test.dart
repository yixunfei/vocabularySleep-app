import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_answer_draft.dart';
import 'package:vocabulary_sleep_app/src/services/memory_algorithm.dart';

void main() {
  final now = DateTime(2026, 10, 30, 23, 59);
  const entry = WordEntry(
    id: 7,
    wordbookId: 1,
    word: 'Alpha',
    meaning: 'first',
  );
  PracticeAnswerDraft prepare(
    PracticeDashboardState before, {
    bool remembered = false,
    bool notebook = true,
    List<String> reasons = const ['recall'],
    WordMemoryProgress? progress,
    WordEntry word = entry,
  }) => PracticeAnswerDraft.prepare(
    before: before,
    rememberedWords: {'other'},
    entry: word,
    remembered: remembered,
    addToWrongNotebook: notebook,
    weakReasonIds: reasons,
    previousProgress: progress,
    now: now,
  );

  test('draft does not mutate input and owns its collection results', () {
    final reasons = ['recall'];
    final before = PracticeDashboardState(
      weakWords: ['old'],
      weakReasonIdsByWord: {'old': reasons},
    );
    final draft = prepare(before);
    reasons.add('spelling');
    expect(before.weakWords, ['old']);
    expect(draft.dashboard.weakReasonIdsByWord['old'], ['recall']);
    expect(() => draft.dashboard.weakWords.add('bad'), throwsUnsupportedError);
    expect(() => draft.rememberedWords.add('bad'), throwsUnsupportedError);
    expect(
      () => draft.dashboard.weakReasonIdsByWord['old']!.clear(),
      throwsUnsupportedError,
    );
  });

  test('remembered removes weak entry and reasons but retains tracking', () {
    final weak = prepare(PracticeDashboardState.defaults);
    final key = entry.collectionReferenceKey.toLowerCase();
    final good = prepare(
      weak.dashboard,
      remembered: true,
      progress: weak.progress,
    );
    expect(good.dashboard.rememberedWords, [key]);
    expect(good.dashboard.weakWords, isEmpty);
    expect(good.dashboard.weakReasonIdsByWord, isEmpty);
    expect(good.dashboard.trackedEntries.single.id, 7);
    expect(good.progress!.timesPlayed, 2);
    expect(good.progress!.timesCorrect, 1);
  });

  test(
    'failure without notebook still updates progress and removes tracking',
    () {
      final good = prepare(PracticeDashboardState.defaults, remembered: true);
      final weak = prepare(
        good.dashboard,
        notebook: false,
        progress: good.progress,
        reasons: ['invalid', ' recall ', 'spelling', 'spelling'],
      );
      expect(weak.dashboard.rememberedWords, isEmpty);
      expect(weak.dashboard.weakWords, isEmpty);
      expect(weak.dashboard.trackedEntries, isEmpty);
      expect(weak.progress!.timesPlayed, 2);
      expect(weak.weakReasonIds, ['recall', 'spelling']);
    },
  );

  test(
    'date rollover resets today only and next review uses captured time',
    () {
      final draft = prepare(
        const PracticeDashboardState(
          date: '2026-10-29',
          todaySessions: 2,
          todayReviewed: 5,
          todayRemembered: 4,
          totalSessions: 10,
          totalReviewed: 100,
          totalRemembered: 70,
        ),
        remembered: true,
      );
      expect(draft.dashboard.date, '2026-10-30');
      expect(draft.dashboard.todaySessions, 0);
      expect(draft.dashboard.todayReviewed, 1);
      expect(draft.dashboard.totalSessions, 10);
      expect(draft.dashboard.totalReviewed, 101);
      expect(draft.progress!.lastPlayed, now);
      expect(
        draft.progress!.nextReview,
        now.add(const Duration(days: 1)).toUtc(),
      );
    },
  );

  test(
    'repeated word attempts keep counting while recent list stays bounded',
    () {
      var dashboard = PracticeDashboardState.defaults;
      final progresses = <int, WordMemoryProgress>{};
      // Independent legacy list oracle: prepend, dedupe, take 40; remove on failure.
      var remembered = <String>[];
      var weak = <String>[];
      final reasons = <String, List<String>>{};
      var correctCount = 0;
      for (var index = 0; index < 250; index++) {
        final id = index % 63 + 1;
        final word = WordEntry(id: id, wordbookId: 1, word: 'word$id');
        final key = word.collectionReferenceKey.toLowerCase();
        final correct = index % 3 != 0;
        final notebook = index % 5 != 0;
        final previous = progresses[id];
        final draft = prepare(
          dashboard,
          word: word,
          remembered: correct,
          notebook: notebook,
          progress: previous,
        );
        if (correct) {
          correctCount++;
          reasons.remove(key);
          remembered = [
            key,
            ...remembered.where((w) => w != key),
          ].take(40).toList();
          weak.remove(key);
        } else {
          remembered.remove(key);
          if (notebook) {
            reasons[key] = ['recall'];
            weak = [key, ...weak.where((w) => w != key)].take(40).toList();
          } else {
            reasons.remove(key);
            weak.remove(key);
          }
        }
        reasons.removeWhere((key, _) => !weak.contains(key));
        final sm2 = MemoryAlgorithm.sm2(
          quality: correct ? 4 : 1,
          previousEaseFactor: previous?.easeFactor ?? 2.5,
          previousInterval: previous?.intervalDays ?? 0,
          consecutiveCorrect: previous?.consecutiveCorrect ?? 0,
          now: now,
        );
        expect(draft.dashboard.rememberedWords, remembered);
        expect(draft.dashboard.weakWords, weak);
        expect(draft.dashboard.totalReviewed, index + 1);
        expect(draft.dashboard.totalRemembered, correctCount);
        expect(draft.dashboard.todayReviewed, index + 1);
        expect(draft.dashboard.weakReasonIdsByWord, reasons);
        expect(draft.trackedEntriesByWord.keys.toSet(), {
          ...remembered,
          ...weak,
        });
        expect(draft.rememberedWords, correct ? {'other', key} : {'other'});
        expect(draft.progress!.timesPlayed, (previous?.timesPlayed ?? 0) + 1);
        expect(draft.progress!.easeFactor, sm2.easeFactor);
        expect(draft.progress!.intervalDays, sm2.intervalDays);
        dashboard = draft.dashboard;
        progresses[id] = draft.progress!;
      }
    },
  );

  test('temporary word remains answerable with no persistent progress', () {
    final draft = prepare(
      PracticeDashboardState.defaults,
      word: const WordEntry(wordbookId: 1, word: 'temporary'),
    );
    expect(draft.progress, isNull);
    expect(draft.dashboard.totalReviewed, 1);
    expect(draft.dashboard.weakWords, isNotEmpty);
  });
}

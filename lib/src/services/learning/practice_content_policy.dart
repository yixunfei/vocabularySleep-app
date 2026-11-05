import 'dart:math';

import '../../models/practice_question_type.dart';
import '../../models/word_entry.dart';
import '../../models/practice_content_index.dart';

export '../../models/practice_content_index.dart' show normalizePracticeText;

bool matchesPracticeSpelling(String answer, String expected) {
  final normalized = normalizePracticeText(expected);
  return normalized.isNotEmpty && normalizePracticeText(answer) == normalized;
}

enum PracticeContentGap { meaning, distractors, spelling }

/// Content is inspected once per queue; neither the source nor persisted
/// question preferences are changed when a particular question falls back.
class PracticeContentPolicy {
  PracticeContentPolicy(Iterable<WordEntry> words, {Random? random})
    : this.fromIndex(
        PracticeContentIndex(words.map((w) => w.displayMeaning)),
        random: random,
      );

  PracticeContentPolicy.fromIndex(PracticeContentIndex index, {Random? random})
    : _random = random ?? Random(),
      _index = index;

  final Random _random;
  final PracticeContentIndex _index;
  Map<String, int> get _meaningIndexes => _index.meaningIndexes;
  List<String> get _meanings => _index.meanings;

  PracticeContentGap? gap(WordEntry word, PracticeQuestionType requested) {
    if (requested == PracticeQuestionType.flashcard ||
        requested == PracticeQuestionType.mixed) {
      return null;
    }
    final meaning = normalizePracticeText(word.displayMeaning);
    if (meaning.isEmpty) return PracticeContentGap.meaning;
    if (requested == PracticeQuestionType.spelling) {
      return normalizePracticeText(word.word).isEmpty
          ? PracticeContentGap.spelling
          : null;
    }
    final eligible =
        _meanings.length - (_meaningIndexes.containsKey(meaning) ? 1 : 0);
    return eligible < 2 ? PracticeContentGap.distractors : null;
  }

  List<PracticeQuestionType> supported(WordEntry word) => [
    PracticeQuestionType.flashcard,
    for (final type in [
      PracticeQuestionType.meaningChoice,
      PracticeQuestionType.spelling,
    ])
      if (gap(word, type) == null) type,
  ];

  List<String> meaningOptions(WordEntry word) {
    if (gap(word, PracticeQuestionType.meaningChoice) != null) return const [];
    final correct = word.displayMeaning.trim();
    final key = normalizePracticeText(correct);
    final excluded = _meaningIndexes[key];
    final count = _meanings.length - (excluded == null ? 0 : 1);
    final swaps = <int, int>{};
    final distractors = <String>[];
    // Partial Fisher-Yates over virtual indices: uniform without replacement,
    // using at most three swaps instead of copying and shuffling the queue.
    for (var i = 0; i < min(3, count); i++) {
      final remaining = count - i;
      final picked = _random.nextInt(remaining);
      final candidate = swaps[picked] ?? picked;
      swaps[picked] = swaps[remaining - 1] ?? remaining - 1;
      final index = excluded != null && candidate >= excluded
          ? candidate + 1
          : candidate;
      distractors.add(_meanings[index]);
    }
    return [correct, ...distractors]..shuffle(_random);
  }
}

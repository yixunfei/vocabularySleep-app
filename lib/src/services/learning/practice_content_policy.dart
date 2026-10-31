import '../../models/practice_question_type.dart';
import '../../models/word_entry.dart';

// Keep letters, digits and combining marks in every script. Accents remain
// significant: changing a word's spelling must not silently become correct.
String normalizePracticeText(String value) => value.toLowerCase().replaceAll(
  RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true),
  '',
);

bool matchesPracticeSpelling(String answer, String expected) {
  final normalized = normalizePracticeText(expected);
  return normalized.isNotEmpty && normalizePracticeText(answer) == normalized;
}

enum PracticeContentGap { meaning, distractors, spelling }

/// Content is inspected once per queue; neither the source nor persisted
/// question preferences are changed when a particular question falls back.
class PracticeContentPolicy {
  PracticeContentPolicy(Iterable<WordEntry> words) {
    for (final word in words) {
      final text = word.displayMeaning.trim();
      final normalized = normalizePracticeText(text);
      if (normalized.isNotEmpty) _meanings.putIfAbsent(normalized, () => text);
    }
  }

  final Map<String, String> _meanings = {};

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
    return _meanings.keys.where((key) => key != meaning).take(2).length < 2
        ? PracticeContentGap.distractors
        : null;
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
    final distractors =
        _meanings.entries
            .where((entry) => entry.key != key)
            .map((entry) => entry.value)
            .toList()
          ..shuffle();
    return [correct, ...distractors.take(3)]..shuffle();
  }
}

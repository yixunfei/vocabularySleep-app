import 'package:flutter_test/flutter_test.dart';

import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/learning/question_generator.dart';

WordEntry _word(int id) => WordEntry(id: id, wordbookId: 1, word: 'word_$id');

void main() {
  const generator = DefaultQuestionGenerator();

  test('explicit preference wins over strategy', () {
    final type = generator.typeFor(
      _word(1),
      weakReasonIds: const ['spelling'],
      preferred: PracticeQuestionType.flashcard,
    );
    expect(type, PracticeQuestionType.flashcard);
  });

  test('weak reason mapping takes priority in mixed mode', () {
    expect(
      generator.typeFor(_word(1), weakReasonIds: const ['spelling']),
      PracticeQuestionType.spelling,
    );
    expect(
      generator.typeFor(_word(2), weakReasonIds: const ['meaning']),
      PracticeQuestionType.meaningChoice,
    );
    expect(
      generator.typeFor(_word(3), weakReasonIds: const ['recall']),
      PracticeQuestionType.meaningChoice,
    );
    expect(
      generator.typeFor(_word(4), weakReasonIds: const ['pronunciation']),
      PracticeQuestionType.flashcard,
    );
  });

  test('first matching weak reason decides', () {
    final type = generator.typeFor(
      _word(1),
      weakReasonIds: const ['meaning', 'spelling'],
    );
    expect(type, PracticeQuestionType.meaningChoice);
  });

  test('no history falls back to deterministic rotation', () {
    expect(
      generator.typeFor(_word(1), position: 0),
      PracticeQuestionType.flashcard,
    );
    expect(
      generator.typeFor(_word(2), position: 1),
      PracticeQuestionType.meaningChoice,
    );
    expect(
      generator.typeFor(_word(3), position: 2),
      PracticeQuestionType.spelling,
    );
    expect(
      generator.typeFor(_word(4), position: 3),
      PracticeQuestionType.flashcard,
    );
  });

  test('rotation is deterministic across calls', () {
    final first = generator.typeFor(_word(1), position: 5);
    final second = generator.typeFor(_word(1), position: 5);
    expect(first, second);
  });
}

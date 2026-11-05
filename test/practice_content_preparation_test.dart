import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_content_policy.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_content_preparation.dart';

void main() {
  for (final size in [0, 100, 101]) {
    test(
      'content preparation preserves rich fields for $size entries',
      () async {
        final words = List<WordEntry>.unmodifiable(
          List.generate(
            size,
            (i) => WordEntry(
              id: i + 1,
              wordbookId: 1,
              word: 'word$i',
              primaryGloss: 'fallback',
              fields: [
                WordFieldItem(
                  key: 'meaning',
                  label: 'Meaning',
                  value: 'meaning$i',
                ),
              ],
            ),
          ),
        );
        final expected = PracticeContentPolicy(words);
        final actual = await preparePracticeContent(words);
        for (final word in words) {
          for (final type in PracticeQuestionType.values) {
            expect(actual.gap(word, type), expected.gap(word, type));
          }
          final options = actual.meaningOptions(word);
          expect(options.toSet(), hasLength(4));
          expect(options, contains(word.displayMeaning));
          expect(options.every((v) => v.startsWith('meaning')), isTrue);
          expect(word.primaryGloss, 'fallback');
        }
      },
    );
  }
}

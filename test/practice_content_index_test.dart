import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/practice_content_index.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_content_policy.dart';

void main() {
  test('content index keeps first spelling and is immutable', () {
    final index = PracticeContentIndex([
      ' First! ',
      'FIRST',
      '---',
      '',
      'élève',
      'eleve',
    ]);
    expect(index.meanings, ['First!', 'élève', 'eleve']);
    expect(index.meaningIndexes, {'first': 0, 'élève': 1, 'eleve': 2});
    expect(() => index.meanings.add('x'), throwsUnsupportedError);
    expect(() => index.meaningIndexes['x'] = 9, throwsUnsupportedError);
  });
  test('reused index keeps seeded options and fallback decisions', () {
    final words = [
      for (var i = 0; i < 200; i++)
        WordEntry(
          wordbookId: 1,
          word: 'word$i',
          meaning: i % 7 == 0 ? '' : 'meaning${i % 17}',
        ),
    ];
    final direct = PracticeContentPolicy(words, random: Random(557));
    final reused = PracticeContentPolicy.fromIndex(
      PracticeContentIndex(words.map((w) => w.displayMeaning)),
      random: Random(557),
    );
    for (final word in words) {
      for (final type in PracticeQuestionType.values) {
        expect(reused.gap(word, type), direct.gap(word, type));
      }
      expect(reused.supported(word), direct.supported(word));
      expect(reused.meaningOptions(word), direct.meaningOptions(word));
    }
  });
}

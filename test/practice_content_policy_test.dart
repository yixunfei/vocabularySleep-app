import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_content_policy.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_round_outcome.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_engine.dart';

WordEntry word(String text, String meaning, {int book = 1, String? uid}) =>
    WordEntry(
      wordbookId: book,
      word: text,
      primaryGloss: meaning,
      entryUid: uid,
      fields: const [],
      rawContent: '',
    );

void main() {
  test('spelling preserves every script and meaningful accent', () {
    for (final value in [
      'élève',
      'Straße',
      'привет',
      'こんにちは',
      'مرحبا',
      '안녕',
      '中文',
      'a\u0301',
    ]) {
      expect(normalizePracticeText(value), isNotEmpty, reason: value);
      expect(matchesPracticeSpelling(value.toUpperCase(), value), isTrue);
      expect(matchesPracticeSpelling('', value), isFalse);
      expect(matchesPracticeSpelling('different', value), isFalse);
    }
    expect(matchesPracticeSpelling('Ice - cream!', 'ice cream'), isTrue);
    expect(matchesPracticeSpelling('eleve', 'élève'), isFalse);
    expect(matchesPracticeSpelling('hello', 'hello / hi'), isFalse);
    expect(matchesPracticeSpelling('', '---'), isFalse);
    expect(matchesPracticeSpelling('...', '---'), isFalse);
  });

  test('choice requires meaning and two distinct valid distractors', () {
    final a = word('a', 'первый');
    final duplicate = word('same', 'ПЕРВЫЙ');
    final b = word('b', 'ثاني');
    final c = word('c', '三番目');
    final policy = PracticeContentPolicy([a, duplicate, b, c, word('x', '')]);
    expect(policy.gap(a, PracticeQuestionType.meaningChoice), isNull);
    final options = policy.meaningOptions(a);
    expect(options.toSet(), {'первый', 'ثاني', '三番目'});
    expect(policy.meaningOptions(word('x', '')), isEmpty);
    final insufficient = PracticeContentPolicy([a, duplicate, b]);
    expect(
      insufficient.gap(a, PracticeQuestionType.meaningChoice),
      PracticeContentGap.distractors,
    );
    expect(insufficient.meaningOptions(a), isEmpty);
  });

  test(
    'four modes share required-content policy without modifying entries',
    () {
      final empty = word('word', '');
      final invalid = word('---', 'meaning');
      final policy = PracticeContentPolicy([empty, invalid]);
      expect(policy.supported(empty), [PracticeQuestionType.flashcard]);
      expect(
        policy.gap(empty, PracticeQuestionType.spelling),
        PracticeContentGap.meaning,
      );
      expect(
        policy.gap(invalid, PracticeQuestionType.spelling),
        PracticeContentGap.spelling,
      );
      expect(policy.gap(empty, PracticeQuestionType.flashcard), isNull);
      expect(policy.gap(empty, PracticeQuestionType.mixed), isNull);
      expect(empty.primaryGloss, '');
    },
  );

  test(
    'latest answers drive unique retry scope while attempts remain separate',
    () {
      final a = word('same', 'same meaning', uid: 'shared');
      final otherBook = word('same', 'same meaning', book: 2, uid: 'shared');
      final hard = word('hard', 'difficult');
      final engine = DefaultPracticeSessionEngine.start(
        sessionId: 'round',
        words: [a, otherBook, a, hard],
      );
      for (final quality in [
        AnswerQuality.again,
        AnswerQuality.again,
        AnswerQuality.good,
        AnswerQuality.hard,
      ]) {
        engine.submitAnswer(
          question: engine.snapshot.currentQuestion!,
          remembered: quality.isRemembered,
          quality: quality,
          weakReasonIds: quality.isRemembered ? [] : ['spelling', 'spelling'],
        );
      }
      final outcome = PracticeRoundOutcome(engine.snapshot);
      expect(outcome.attempts, 4);
      expect(outcome.uniqueCount, 3);
      expect(outcome.reinforce, [otherBook, hard]);
      expect(outcome.remembered, [a, hard]);
      expect(outcome.reasonCounts, {'spelling': 1});
      final restored = DefaultPracticeSessionEngine.restore(engine.snapshot);
      expect(PracticeRoundOutcome(restored.snapshot).reinforce, [
        otherBook,
        hard,
      ]);
    },
  );
}

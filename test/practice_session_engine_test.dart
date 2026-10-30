import 'package:flutter_test/flutter_test.dart';

import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_engine.dart';

WordEntry _word(int id) => WordEntry(id: id, wordbookId: 1, word: 'word_$id');

void main() {
  test('empty session is already completed', () {
    final engine = DefaultPracticeSessionEngine.start(
      sessionId: 'empty',
      words: [],
    );
    expect(engine.snapshot.isCompleted, isTrue);
    engine.pause();
    expect(engine.snapshot.isCompleted, isTrue);
  });

  test('restored session owns its lists and answer reasons', () {
    final words = [_word(1), _word(2)];
    final reasons = ['meaning'];
    final answers = [
      PracticeAnswerRecord(
        questionIndex: 0,
        wordId: 1,
        remembered: false,
        weakReasonIds: reasons,
      ),
    ];
    final engine = DefaultPracticeSessionEngine.restore(
      PracticeSessionSnapshot(
        sessionId: 'restored',
        words: words,
        currentIndex: 1,
        answers: answers,
        status: PracticeSessionStatus.paused,
      ),
    );
    words.clear();
    answers.clear();
    reasons.clear();
    expect(engine.snapshot.currentWord?.id, 2);
    expect(engine.snapshot.answers.single.weakReasonIds, ['meaning']);
    expect(() => engine.snapshot.words.clear(), throwsUnsupportedError);
    expect(() => engine.snapshot.answers.clear(), throwsUnsupportedError);
    expect(
      () => engine.snapshot.answers.single.weakReasonIds.clear(),
      throwsUnsupportedError,
    );
  });

  final words = <WordEntry>[_word(1), _word(2), _word(3)];

  group('DefaultPracticeSessionEngine lifecycle', () {
    test('starts active at first word with empty answers', () {
      final engine = DefaultPracticeSessionEngine.start(
        sessionId: 's-1',
        words: words,
      );
      final snapshot = engine.snapshot;

      expect(snapshot.sessionId, 's-1');
      expect(snapshot.status, PracticeSessionStatus.active);
      expect(snapshot.currentWord?.id, 1);
      expect(snapshot.answeredCount, 0);
      expect(snapshot.totalCount, 3);
    });

    test('submitAnswer advances and completes after last word', () {
      final engine = DefaultPracticeSessionEngine.start(
        sessionId: 's-2',
        words: words,
      );

      engine.submitAnswer(
        question: engine.snapshot.currentQuestion!,
        remembered: true,
      );
      expect(engine.snapshot.currentWord?.id, 2);
      expect(engine.snapshot.rememberedCount, 1);

      engine.submitAnswer(
        question: engine.snapshot.currentQuestion!,
        remembered: false,
        weakReasonIds: const ['meaning'],
      );
      expect(engine.snapshot.currentWord?.id, 3);

      final done = engine.submitAnswer(
        question: engine.snapshot.currentQuestion!,
        remembered: true,
      );
      expect(done.status, PracticeSessionStatus.completed);
      expect(done.currentWord, isNull);
      expect(done.answeredCount, 3);
      expect(done.rememberedCount, 2);
    });

    test('duplicate word in different positions is answered separately', () {
      final engine = DefaultPracticeSessionEngine.start(
        sessionId: 's-3',
        words: <WordEntry>[_word(1), _word(1), _word(2)],
      );

      engine.submitAnswer(
        question: engine.snapshot.currentQuestion!,
        remembered: true,
      );
      expect(engine.snapshot.answeredCount, 1);
      expect(engine.snapshot.currentWord?.id, 1);

      // 第二次遇到同词是合法的新题位，不得按 wordId 去重。
      engine.submitAnswer(
        question: engine.snapshot.currentQuestion!,
        remembered: false,
      );
      expect(engine.snapshot.answeredCount, 2);
      expect(engine.snapshot.answers.first.remembered, isTrue);
      expect(engine.snapshot.answers.last.remembered, isFalse);
      expect(engine.snapshot.currentWord?.id, 2);
    });

    test('pause blocks submission until resumed', () {
      final engine = DefaultPracticeSessionEngine.start(
        sessionId: 's-4',
        words: words,
      );

      engine.pause();
      expect(engine.snapshot.status, PracticeSessionStatus.paused);

      final blocked = engine.submitAnswer(
        question: engine.snapshot.currentQuestion!,
        remembered: true,
      );
      expect(blocked.answeredCount, 0);

      engine.resume();
      expect(engine.snapshot.status, PracticeSessionStatus.active);

      engine.submitAnswer(
        question: engine.snapshot.currentQuestion!,
        remembered: true,
      );
      expect(engine.snapshot.answeredCount, 1);
    });

    test('completed session ignores further submissions', () {
      final engine = DefaultPracticeSessionEngine.start(
        sessionId: 's-5',
        words: <WordEntry>[_word(1)],
      );

      final question = engine.snapshot.currentQuestion!;
      engine.submitAnswer(question: question, remembered: true);
      final completed = engine.snapshot;
      final ignored = engine.submitAnswer(
        question: question,
        remembered: false,
      );

      expect(identical(completed, ignored), isTrue);
      expect(completed.answeredCount, 1);
    });
  });

  group('DefaultPracticeSessionEngine restore', () {
    test('restores snapshot and continues from cursor', () {
      final original = DefaultPracticeSessionEngine.start(
        sessionId: 's-6',
        words: words,
      );
      original.submitAnswer(
        question: original.snapshot.currentQuestion!,
        remembered: false,
      );
      original.pause();

      final restored = DefaultPracticeSessionEngine.restore(original.snapshot);
      expect(restored.snapshot.sessionId, 's-6');
      expect(restored.snapshot.status, PracticeSessionStatus.paused);
      expect(restored.snapshot.answeredCount, 1);
      expect(restored.snapshot.currentWord?.id, 2);

      restored.resume();
      restored.submitAnswer(
        question: restored.snapshot.currentQuestion!,
        remembered: true,
      );
      expect(restored.snapshot.answeredCount, 2);
    });
  });
}

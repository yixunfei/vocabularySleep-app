import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_engine.dart';

const _words = [
  WordEntry(id: 1, wordbookId: 1, word: 'alpha'),
  WordEntry(id: 1, wordbookId: 1, word: 'alpha'),
  WordEntry(wordbookId: 1, word: 'transient'),
];

DefaultPracticeSessionEngine _start(String id) =>
    DefaultPracticeSessionEngine.start(sessionId: id, words: _words);

void main() {
  test('same question replay never answers the next identical word', () {
    final engine = _start('same');
    final first = engine.snapshot.currentQuestion!;
    final committed = engine.submitAnswer(question: first, remembered: true);
    expect(
      identical(
        engine.submitAnswer(question: first, remembered: false),
        committed,
      ),
      isTrue,
    );
    expect(engine.snapshot.currentIndex, 1);
    engine.submitAnswer(
      question: engine.snapshot.currentQuestion!,
      remembered: false,
    );
    expect(engine.snapshot.answeredCount, 2);
    expect(engine.snapshot.rememberedCount, 1);
  });

  test('another session and future or negative positions never advance', () {
    final engine = _start('current');
    final original = engine.snapshot;
    for (final question in [
      const PracticeQuestionIdentity(sessionId: 'old', index: 0),
      const PracticeQuestionIdentity(sessionId: 'current', index: 1),
      const PracticeQuestionIdentity(sessionId: 'current', index: -1),
    ]) {
      expect(
        identical(
          engine.submitAnswer(question: question, remembered: true),
          original,
        ),
        isTrue,
      );
    }
  });

  test('transient and nonpositive database IDs are valid queue items', () {
    final engine = DefaultPracticeSessionEngine.start(
      sessionId: 'local',
      words: const [
        WordEntry(wordbookId: 1, word: 'null'),
        WordEntry(id: 0, wordbookId: 1, word: 'zero'),
        WordEntry(id: -1, wordbookId: 1, word: 'negative'),
      ],
    );
    while (!engine.snapshot.isCompleted) {
      engine.submitAnswer(
        question: engine.snapshot.currentQuestion!,
        remembered: true,
      );
    }
    expect(engine.snapshot.answers.map((answer) => answer.wordId), [
      null,
      0,
      -1,
    ]);
    expect(engine.snapshot.rememberedCount, 3);
  });

  test(
    'paused restore rejects replay then accepts the next queue position',
    () {
      final original = _start('restore');
      final first = original.snapshot.currentQuestion!;
      original.submitAnswer(question: first, remembered: false);
      final checkpoint = original.pause();
      final restored = DefaultPracticeSessionEngine.restore(checkpoint);
      final next = restored.snapshot.currentQuestion!;
      expect(
        identical(
          restored.submitAnswer(question: next, remembered: true),
          checkpoint,
        ),
        isTrue,
      );
      restored.resume();
      restored.submitAnswer(question: first, remembered: true);
      expect(restored.snapshot.answeredCount, 1);
      restored.submitAnswer(question: next, remembered: true);
      expect(restored.snapshot.currentIndex, 2);
      expect(restored.snapshot.answeredCount, 2);
      expect(original.snapshot.currentIndex, 1);
    },
  );

  test('snapshots and answer reasons own their lists from creation', () {
    final words = _words.toList();
    final reasons = ['recall'];
    final answers = [
      PracticeAnswerRecord(
        questionIndex: 0,
        wordId: 1,
        remembered: false,
        weakReasonIds: reasons,
      ),
    ];
    final snapshot = PracticeSessionSnapshot(
      sessionId: 'owned',
      words: words,
      currentIndex: 1,
      answers: answers,
      status: PracticeSessionStatus.active,
    );
    words.clear();
    answers.clear();
    reasons.clear();
    expect(snapshot.currentWord?.id, 1);
    expect(snapshot.answers.single.weakReasonIds, ['recall']);
    expect(() => snapshot.words.clear(), throwsUnsupportedError);
    expect(() => snapshot.answers.clear(), throwsUnsupportedError);
    expect(
      () => snapshot.answers.single.weakReasonIds.clear(),
      throwsUnsupportedError,
    );
  });

  _registerInvalidSnapshots();
}

void _registerInvalidSnapshots() {
  for (final index in [-1, 4]) {
    test('snapshot rejects out of range cursor $index', () {
      expect(() => _snapshot(index: index), throwsArgumentError);
    });
  }
  test('snapshot rejects empty session identity', () {
    expect(() => _snapshot(sessionId: '  '), throwsArgumentError);
    expect(() => _start(''), throwsArgumentError);
  });
  test('snapshot rejects cursor ahead of answers', () {
    expect(() => _snapshot(index: 1), throwsArgumentError);
  });
  test('snapshot rejects completed status before queue end', () {
    expect(
      () => _snapshot(status: PracticeSessionStatus.completed),
      throwsArgumentError,
    );
  });
  test('snapshot rejects active or paused state at queue end', () {
    for (final status in [
      PracticeSessionStatus.active,
      PracticeSessionStatus.paused,
    ]) {
      expect(
        () => PracticeSessionSnapshot(
          sessionId: 'empty',
          words: const [],
          currentIndex: 0,
          answers: const [],
          status: status,
        ),
        throwsArgumentError,
      );
    }
  });
  test('snapshot rejects an answer from another position or word', () {
    for (final record in [
      PracticeAnswerRecord(questionIndex: 1, wordId: 1, remembered: true),
      PracticeAnswerRecord(questionIndex: 0, wordId: 9, remembered: true),
    ]) {
      expect(() => _snapshot(index: 1, answers: [record]), throwsArgumentError);
    }
  });
}

PracticeSessionSnapshot _snapshot({
  String sessionId = 'valid',
  int index = 0,
  List<PracticeAnswerRecord> answers = const [],
  PracticeSessionStatus status = PracticeSessionStatus.active,
}) => PracticeSessionSnapshot(
  sessionId: sessionId,
  words: _words,
  currentIndex: index,
  answers: answers,
  status: status,
);

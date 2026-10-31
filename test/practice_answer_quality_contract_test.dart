import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/practice_answer_evaluation.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovered_session.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_record.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_answer_draft.dart';
import 'package:vocabulary_sleep_app/src/services/memory_algorithm.dart';

void main() {
  const word = WordEntry(id: 1, wordbookId: 1, word: 'alpha', fields: []);
  Map<String, dynamic> payload(AnswerQuality q, {bool? correct}) =>
      jsonDecode(
            PracticeSessionSubmission(
              question: const PracticeQuestionIdentity(
                sessionId: 'q',
                index: 0,
              ),
              entry: word,
              remembered: q.isRemembered,
              quality: q,
              createdAt: DateTime(2026, 10, 31),
              objectiveCorrect: correct,
              questionType: correct == null ? 'flashcard' : 'spelling',
            ).payload,
          )
          as Map<String, dynamic>;
  for (final q in AnswerQuality.values) {
    test(
      'quality ${q.name} preserves receipt and drives the actual SM2 draft',
      () {
        final input = payload(q);
        final restored = PracticeRecoveredAnswer(0, jsonEncode(input));
        expect(restored.quality, q.toSm2Quality());
        final draft = PracticeAnswerDraft.prepare(
          before: const PracticeDashboardState(),
          rememberedWords: {},
          entry: word,
          remembered: q.isRemembered,
          answerQuality: q,
          addToWrongNotebook: true,
          weakReasonIds: ['recall'],
          previousProgress: null,
          now: DateTime(2026, 10, 31),
        );
        final expected = MemoryAlgorithm.sm2(
          quality: q.toSm2Quality(),
          previousEaseFactor: 2.5,
          previousInterval: 0,
          consecutiveCorrect: 0,
          now: DateTime(2026, 10, 31),
        );
        expect(draft.progress!.easeFactor, expected.easeFactor);
        expect(draft.progress!.nextReview, DateTime.parse(expected.nextReview));
      },
    );
  }
  test(
    'legacy boolean receipts keep their original interpretation without objective claims',
    () {
      for (final q in [AnswerQuality.again, AnswerQuality.good]) {
        final old = payload(q)
          ..remove('answerVersion')
          ..remove('objectiveCorrect')
          ..remove('adviceDecision')
          ..remove('suggestedReason');
        final receipt = PracticeRecoveredAnswer(0, jsonEncode(old));
        expect(receipt.quality, q.toSm2Quality());
        expect(receipt.objectiveCorrect, isNull);
        old['objectiveCorrect'] = true;
        old['adviceDecision'] = 'accepted';
        final unversioned = PracticeRecoveredAnswer(0, jsonEncode(old));
        expect(unversioned.objectiveCorrect, isNull);
        expect(unversioned.data['adviceDecision'], 'none');
      }
    },
  );
  test('correct but guessed is separately correct and again', () {
    final e = PracticeAnswerEvaluation.fromPayload(
      payload(AnswerQuality.again, correct: true),
    );
    expect(e.objectiveCorrect, true);
    expect(e.quality.isRemembered, false);
  });
  test(
    'wrong objective cannot be promoted; unsupported or inconsistent versions reject',
    () {
      for (final bad in [
        {
          ...payload(AnswerQuality.good),
          'objectiveCorrect': false,
          'questionType': 'spelling',
        },
        {...payload(AnswerQuality.easy), 'remembered': false},
        {...payload(AnswerQuality.good), 'answerVersion': 9},
        {...payload(AnswerQuality.good), 'quality': 2},
        {...payload(AnswerQuality.good), 'objectiveCorrect': 'true'},
        {...payload(AnswerQuality.good), 'objectiveCorrect': true},
      ]) {
        expect(
          () => PracticeAnswerEvaluation.fromPayload(bad),
          throwsFormatException,
        );
      }
    },
  );
  test('advice decisions are explicit and accepted tags must be present', () {
    final base = payload(AnswerQuality.again);
    for (final decision in ['accepted', 'modified', 'ignored']) {
      final e = PracticeAnswerEvaluation.fromPayload({
        ...base,
        'suggestedReason': 'spelling',
        'adviceDecision': decision,
        'weakReasonIds': ['spelling'],
      });
      expect(e.adviceDecision, decision);
    }
    expect(
      () => PracticeAnswerEvaluation.fromPayload({
        ...base,
        'adviceDecision': 'accepted',
        'suggestedReason': 'meaning',
      }),
      throwsFormatException,
    );
  });
  test(
    'history independently round trips quality and objective counters; legacy stays unknown',
    () {
      final record = PracticeSessionRecord(
        title: 'q',
        practicedAt: DateTime(2026, 10, 31),
        total: 4,
        remembered: 3,
        qualityCounts: const {'again': 1, 'hard': 1, 'good': 1, 'easy': 1},
        objectiveAnswered: 2,
        objectiveCorrect: 2,
      );
      final copy = PracticeSessionRecord.fromMap(record.toMap());
      expect(copy.qualityCounts, record.qualityCounts);
      expect(copy.objectiveCorrect, 2);
      expect(copy.objectiveAnswered, 2);
      final old = PracticeSessionRecord.fromMap({'total': 4, 'remembered': 3});
      expect(old.qualityCounts, isEmpty);
      expect(old.objectiveAnswered, 0);
    },
  );
}

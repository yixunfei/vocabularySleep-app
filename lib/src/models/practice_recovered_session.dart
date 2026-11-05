import 'dart:convert';
import 'practice_content_index.dart';

import 'practice_recovery_context.dart';
import 'practice_question_type.dart';
import 'practice_session_snapshot.dart';
import 'word_entry.dart';
import 'practice_answer_evaluation.dart';
import 'answer_quality.dart';

final class PracticeRecoveredAnswer {
  PracticeRecoveredAnswer(this.index, this.payload) {
    if (index < 0 || utf8.encode(payload).length > 16384) {
      throw const FormatException('Invalid recovery receipt envelope');
    }
    final input = (jsonDecode(payload) as Map).cast<String, Object?>();
    WordEntry.fromJsonMap((input['entry'] as Map).cast<String, Object?>());
    if (input['questionType'] != null &&
        !PracticeQuestionType.values.any(
          (t) => t.storageValue == input['questionType'],
        )) {
      throw const FormatException('Invalid committed question type');
    }
    if (input['recoveryView'] != null) {
      PracticeRecoveryContext.validateView(input['recoveryView'] as Map);
    }
    if (input['remembered'] is! bool ||
        input['addToTask'] is! bool ||
        input['addToWrongNotebook'] is! bool ||
        input['weakReasonIds'] is! List ||
        (input['weakReasonIds'] as List).length > 32 ||
        !(input['weakReasonIds'] as List).every((r) => r is String)) {
      throw const FormatException('Invalid committed recovery answer');
    }
    final remembered = input['remembered'] as bool;
    final quality = input['quality'] ?? (remembered ? 4 : 1);
    final evaluation = PracticeAnswerEvaluation.fromPayload(input);
    DateTime.parse(input['createdAt'] as String);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(input['dateKey'] as String)) {
      throw const FormatException('Invalid committed answer date');
    }
    data =
        (_freezeRecoveryValue({
                  ...input,
                  'quality': quality,
                  'objectiveCorrect': evaluation.objectiveCorrect,
                  'adviceDecision': evaluation.adviceDecision,
                  'suggestedReason': evaluation.suggestedReason,
                })
                as Map)
            .cast<String, Object?>();
  }
  final int index;
  final String payload;
  late final Map<String, Object?> data;
  int? get wordId => (data['entry'] as Map)['id'] as int?;
  bool get remembered => data['remembered'] as bool;
  int get quality => data['quality'] as int;
  bool? get objectiveCorrect => data['objectiveCorrect'] as bool?;
  List<String> get weakReasonIds =>
      List.unmodifiable((data['weakReasonIds'] as List).cast<String>());
}

/// Actual resolved words plus original committed receipts; reading has no effects.
final class PracticeRecoveredSession {
  PracticeRecoveredSession({
    required this.definition,
    required Map view,
    required this.status,
    required this.cursor,
    required List<WordEntry> words,
    required List<PracticeRecoveredAnswer> answers,
    this.contentIndex,
  }) : view = PracticeRecoveryContext.validateView(view),
       words = List.unmodifiable(words),
       answers = List.unmodifiable(answers) {
    final definitionData = PracticeRecoveryContext.validateDefinition(
      definition,
    );
    _sessionId = definitionData['sessionId'] as String;
    final queue = definitionData['queue'] as List;
    if (queue.length != words.length) {
      throw const FormatException('Recovery content length mismatch');
    }
    for (var i = 0; i < words.length; i++) {
      if (!PracticeRecoveryContext.matches(queue[i] as Map, words[i])) {
        throw const FormatException('Resolved recovery identity mismatch');
      }
    }
    if (!['active', 'paused', 'completed', 'abandoned'].contains(status) ||
        answers.length != cursor ||
        cursor > words.length ||
        cursor < 0 ||
        (status == 'completed') != (cursor == words.length)) {
      throw const FormatException('Recovery checkpoint mismatch');
    }
    for (var i = 0; i < answers.length; i++) {
      final captured = WordEntry.fromJsonMap(
        (answers[i].data['entry'] as Map).cast<String, Object?>(),
      );
      if (answers[i].index != i ||
          answers[i].wordId != words[i].id ||
          captured.wordbookId != words[i].wordbookId ||
          captured.entryUid != words[i].entryUid ||
          captured.word != words[i].word) {
        throw const FormatException('Recovery receipt mismatch');
      }
    }
  }
  final String definition;
  final Map<String, Object?> view;
  final String status;
  final int cursor;
  final List<WordEntry> words;
  final List<PracticeRecoveredAnswer> answers;
  // Optional derived content from the same validated worker queue, never disk data.
  final PracticeContentIndex? contentIndex;
  Map<String, dynamic> get context =>
      PracticeRecoveryContext.validateDefinition(definition);
  late final String _sessionId;
  String get sessionId => _sessionId;
  late final PracticeRecoveryContext recoveryContext =
      PracticeRecoveryContext.fromDefinition(definition);
  PracticeSessionSnapshot get engineSnapshot {
    if (status == 'abandoned') {
      throw StateError('Abandoned session cannot resume');
    }
    return PracticeSessionSnapshot(
      sessionId: sessionId,
      words: words,
      currentIndex: cursor,
      answers: answers
          .map(
            (a) => PracticeAnswerRecord(
              questionIndex: a.index,
              wordId: a.wordId,
              remembered: a.remembered,
              quality: AnswerQuality.fromSm2Quality(a.quality),
              objectiveCorrect: a.objectiveCorrect,
              weakReasonIds: a.weakReasonIds,
            ),
          )
          .toList(),
      status: status == 'completed'
          ? PracticeSessionStatus.completed
          : PracticeSessionStatus.paused,
    );
  }
}

Object? _freezeRecoveryValue(Object? value) {
  if (value is Map) {
    return Map.unmodifiable(
      value.map((k, v) => MapEntry(k, _freezeRecoveryValue(v))),
    );
  }
  if (value is List) return List.unmodifiable(value.map(_freezeRecoveryValue));
  return value;
}

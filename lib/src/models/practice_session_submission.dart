import 'dart:convert';

import 'practice_session_snapshot.dart';
import 'settings_dto.dart';
import 'word_entry.dart';
import 'answer_quality.dart';
import 'practice_answer_evaluation.dart';

/// Captures identity, local day and input once. Retry this same immutable payload.
final class PracticeSessionSubmission {
  PracticeSessionSubmission({
    required PracticeQuestionIdentity question,
    required WordEntry entry,
    required bool remembered,
    required DateTime createdAt,
    bool addToWrongNotebook = true,
    bool addToTask = false,
    List<String> weakReasonIds = const [],
    Map<String, Object?>? recoveryView,
    String? questionType,
    AnswerQuality? quality,
    bool? objectiveCorrect,
    String adviceDecision = 'none',
    String? suggestedReason,
    String? contentSnapshotId,
  }) : wordId = entry.id,
       sessionId = question.sessionId,
       questionIndex = question.index,
       payload = jsonEncode({
         'entry': PracticeTrackedEntrySnapshot.fromWordEntry(entry).toJsonMap(),
         if (contentSnapshotId != null) ...{
           'contentSnapshotId': contentSnapshotId,
           'contentReference': jsonDecode(entry.sourcePayloadJson ?? 'null'),
         },
         'remembered': remembered,
         'answerVersion': 2,
         'quality': (quality ?? AnswerQuality.fromRemembered(remembered))
             .toSm2Quality(),
         'objectiveCorrect': objectiveCorrect,
         'adviceDecision': adviceDecision,
         'suggestedReason': suggestedReason,
         if (questionType != null) 'questionType': questionType,
         if (recoveryView != null) 'recoveryView': recoveryView,
         'createdAt': createdAt.toUtc().toIso8601String(),
         'dateKey':
             '${createdAt.year}-${createdAt.month.toString().padLeft(2, '0')}-${createdAt.day.toString().padLeft(2, '0')}',
         'addToWrongNotebook': addToWrongNotebook,
         'addToTask': addToTask,
         'weakReasonIds': weakReasonIds,
       }) {
    PracticeAnswerEvaluation.fromPayload(jsonDecode(payload) as Map);
    if (sessionId.trim().isEmpty ||
        questionIndex < 0 ||
        weakReasonIds.length > 32 ||
        utf8.encode(payload).length > 16384) {
      throw ArgumentError('Invalid or oversized practice submission');
    }
  }

  final String sessionId;
  final int? wordId;
  final int questionIndex;
  final String payload;
}

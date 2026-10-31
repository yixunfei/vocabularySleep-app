import 'answer_quality.dart';
import 'practice_session_record.dart';

/// Versioned receipt interpretation. Old bytes remain untouched for replay.
final class PracticeAnswerEvaluation {
  PracticeAnswerEvaluation.fromPayload(Map input) {
    final version = input['answerVersion'] ?? 1;
    final remembered = input['remembered'];
    if (remembered is! bool ||
        version is! int ||
        (version != 1 && version != 2)) {
      throw const FormatException('Unsupported answer version');
    }
    final raw = input['quality'] ?? (remembered ? 4 : 1);
    if ((version == 2 && !input.containsKey('quality')) ||
        raw is! int ||
        ![1, 3, 4, 5].contains(raw) ||
        (version == 1 && raw != (remembered ? 4 : 1))) {
      throw const FormatException('Invalid answer quality');
    }
    quality = AnswerQuality.fromSm2Quality(raw);
    if (quality.isRemembered != remembered) {
      throw const FormatException('Quality and recall disagree');
    }
    final objective = version == 1 ? null : input['objectiveCorrect'];
    if ((version == 2 && !input.containsKey('objectiveCorrect')) ||
        (objective != null && objective is! bool) ||
        (objective == false && quality != AnswerQuality.again)) {
      throw const FormatException('Invalid objective evaluation');
    }
    if (objective != null &&
        !['meaning_choice', 'spelling'].contains(input['questionType'])) {
      throw const FormatException(
        'Objective answer lacks an objective question type',
      );
    }
    objectiveCorrect = objective as bool?;
    final decision = version == 1 ? 'none' : input['adviceDecision'];
    final suggestion = version == 1 ? null : input['suggestedReason'];
    if (!['none', 'accepted', 'modified', 'ignored'].contains(decision) ||
        (suggestion != null && !practiceWeakReasonIds.contains(suggestion)) ||
        (decision == 'accepted' &&
            (suggestion == null ||
                input['weakReasonIds'] is! List ||
                !(input['weakReasonIds'] as List).contains(suggestion)))) {
      throw const FormatException('Invalid reason advice decision');
    }
    adviceDecision = decision as String;
    suggestedReason = suggestion as String?;
  }

  late final AnswerQuality quality;
  late final bool? objectiveCorrect;
  late final String adviceDecision;
  late final String? suggestedReason;
}

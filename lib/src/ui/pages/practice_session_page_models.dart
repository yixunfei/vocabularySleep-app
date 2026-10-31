part of 'practice_session_page.dart';

class _PracticeSaveAttempt {
  _PracticeSaveAttempt({
    required this.question,
    required this.current,
    required this.remembered,
    required this.quality,
    required this.objectiveCorrect,
    this.adviceDecision = 'none',
    this.suggestedReason,
    required this.addToWrongNotebook,
    required List<String> weakReasonIds,
    required this.addToTask,
    required this.title,
    required this.words,
  }) : weakReasonIds = List.unmodifiable(weakReasonIds),
       createdAt = DateTime.now();
  final PracticeQuestionIdentity question;
  final WordEntry current;
  final bool remembered;
  final AnswerQuality quality;
  final bool? objectiveCorrect;
  final String adviceDecision;
  final String? suggestedReason;
  final bool addToWrongNotebook;
  final List<String> weakReasonIds;
  final bool addToTask;
  final String title;
  final List<WordEntry> words;
  final DateTime createdAt;
  PracticeSessionSubmission? submission;
}

class _PracticeAnswerDecision {
  const _PracticeAnswerDecision({
    this.quality,
    this.adviceDecision = 'none',
    this.suggestedReason,
    this.addToWrongNotebook = true,
    this.weakReasonIds = const <String>[],
  });

  final bool addToWrongNotebook;
  final List<String> weakReasonIds;
  final AnswerQuality? quality;
  final String adviceDecision;
  final String? suggestedReason;
}

class _PendingPracticeAnswerFeedback {
  const _PendingPracticeAnswerFeedback({
    required this.question,
    required this.confirmationToken,
    required this.current,
    required this.remembered,
    this.quality,
    this.objectiveCorrect,
    this.suggestedReason = 'recall',
    this.fromHistory = false,
    this.adviceDecision = 'none',
    required this.addToWrongNotebook,
    required this.weakReasonIds,
  });

  final PracticeQuestionIdentity question;
  final Object confirmationToken;
  final WordEntry current;
  final bool remembered;
  final AnswerQuality? quality;
  AnswerQuality get resolvedQuality =>
      quality ?? AnswerQuality.fromRemembered(remembered);
  final bool? objectiveCorrect;
  final String suggestedReason;
  final bool fromHistory;
  final String adviceDecision;
  final bool addToWrongNotebook;
  final List<String> weakReasonIds;

  _PendingPracticeAnswerFeedback copyWith({
    AnswerQuality? quality,
    String? adviceDecision,
    bool? addToWrongNotebook,
    List<String>? weakReasonIds,
  }) {
    return _PendingPracticeAnswerFeedback(
      question: question,
      confirmationToken: confirmationToken,
      current: current,
      remembered: quality?.isRemembered ?? remembered,
      quality: quality ?? this.quality,
      objectiveCorrect: objectiveCorrect,
      suggestedReason: suggestedReason,
      fromHistory: fromHistory,
      adviceDecision: adviceDecision ?? this.adviceDecision,
      addToWrongNotebook: addToWrongNotebook ?? this.addToWrongNotebook,
      weakReasonIds: weakReasonIds ?? this.weakReasonIds,
    );
  }
}

class _PracticeMeaningCandidate {
  const _PracticeMeaningCandidate({
    required this.meaning,
    required this.normalizedMeaning,
  });

  final String meaning;
  final String normalizedMeaning;
}

part of 'practice_session_page.dart';

class _PracticeSaveAttempt {
  _PracticeSaveAttempt({
    required this.question,
    required this.current,
    required this.remembered,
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
    this.addToWrongNotebook = true,
    this.weakReasonIds = const <String>[],
  });

  final bool addToWrongNotebook;
  final List<String> weakReasonIds;
}

class _PendingPracticeAnswerFeedback {
  const _PendingPracticeAnswerFeedback({
    required this.question,
    required this.confirmationToken,
    required this.current,
    required this.remembered,
    required this.addToWrongNotebook,
    required this.weakReasonIds,
  });

  final PracticeQuestionIdentity question;
  final Object confirmationToken;
  final WordEntry current;
  final bool remembered;
  final bool addToWrongNotebook;
  final List<String> weakReasonIds;

  _PendingPracticeAnswerFeedback copyWith({
    bool? addToWrongNotebook,
    List<String>? weakReasonIds,
  }) {
    return _PendingPracticeAnswerFeedback(
      question: question,
      confirmationToken: confirmationToken,
      current: current,
      remembered: remembered,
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

part of 'practice_session_page.dart';

extension _PracticeSessionAnswers on _PracticeSessionPageState {
  Future<void> _markResult(
    AppState state,
    bool remembered, {
    required int questionRevision,
    List<String> weakReasonIds = const <String>[],
  }) async {
    final current = _currentWord;
    final question = _currentQuestion;
    if (current == null ||
        _preparationStatus != PracticePreparationStatus.ready ||
        _saveAttempt != null ||
        question == null ||
        !mounted ||
        questionRevision != _questionRevision ||
        _answerConfirmationPending ||
        _pendingAnswerFeedback != null ||
        !state.isModuleEnabled(ModuleIds.practice)) {
      return;
    }
    final objectiveCorrect =
        _resolvedQuestionType == PracticeQuestionType.flashcard
        ? null
        : (_objectiveAnswered ? _objectiveCorrect : null);
    final resolvedWeakReasonIds = remembered
        ? const <String>[]
        : (weakReasonIds.isNotEmpty
              ? weakReasonIds
              : (_selectedWeakReasons.isEmpty
                    ? const <String>['recall']
                    : _selectedWeakReasons.toList(growable: false)));
    if (!_answerFeedbackDialogEnabled) {
      _applyAnswerResult(
        state,
        question: question,
        current: current,
        remembered: remembered,
        objectiveCorrect: objectiveCorrect,
        weakReasonIds: resolvedWeakReasonIds,
        addToWrongNotebook: !remembered,
      );
      return;
    }
    final suggestion = _reasonSuggestion(state, current);
    if (_usesInlineAnswerFeedback) {
      _updateSession(() {
        _pendingAnswerFeedback = _PendingPracticeAnswerFeedback(
          question: question,
          confirmationToken: Object(),
          current: current,
          remembered: remembered,
          objectiveCorrect: objectiveCorrect,
          suggestedReason: suggestion.$1,
          fromHistory: suggestion.$2,
          addToWrongNotebook: !remembered,
          weakReasonIds: resolvedWeakReasonIds,
        );
      });
      return;
    }
    // 弹窗的 Future 完成前锁定提交，遮罩不能防止同帧已排队的回调。
    _answerConfirmationPending = true;
    _PracticeAnswerDecision? decision;
    try {
      decision = await _showAnswerFeedbackDialog(
        state,
        current: current,
        remembered: remembered,
        weakReasonIds: resolvedWeakReasonIds,
        objectiveCorrect: objectiveCorrect,
        suggestedReason: suggestion.$1,
        fromHistory: suggestion.$2,
      );
    } finally {
      _answerConfirmationPending = false;
    }
    if (!mounted || decision == null || questionRevision != _questionRevision) {
      return;
    }
    _applyAnswerResult(
      state,
      question: question,
      current: current,
      remembered: (decision.quality ?? AnswerQuality.fromRemembered(remembered))
          .isRemembered,
      quality: decision.quality,
      objectiveCorrect: objectiveCorrect,
      adviceDecision: decision.adviceDecision,
      suggestedReason: decision.suggestedReason,
      weakReasonIds: decision.weakReasonIds,
      addToWrongNotebook: decision.quality?.isRemembered == true
          ? false
          : decision.addToWrongNotebook,
    );
  }

  void _applyAnswerResult(
    AppState state, {
    required PracticeQuestionIdentity question,
    required WordEntry current,
    required bool remembered,
    AnswerQuality? quality,
    bool? objectiveCorrect,
    String adviceDecision = 'none',
    String? suggestedReason,
    required List<String> weakReasonIds,
    required bool addToWrongNotebook,
  }) {
    if (!mounted ||
        _preparationStatus != PracticePreparationStatus.ready ||
        _saveAttempt != null ||
        question != _currentQuestion ||
        !state.isModuleEnabled(ModuleIds.practice)) {
      return;
    }
    _saveAttempt = _PracticeSaveAttempt(
      question: question,
      current: current,
      remembered: remembered,
      quality: quality ?? AnswerQuality.fromRemembered(remembered),
      objectiveCorrect: objectiveCorrect,
      adviceDecision: remembered ? 'none' : adviceDecision,
      suggestedReason: suggestedReason,
      weakReasonIds: weakReasonIds,
      addToWrongNotebook: addToWrongNotebook,
      addToTask:
          !remembered && _autoAddWeakWordsToTask && !state.isTaskEntry(current),
      title: widget.title,
      words: _sessionWords,
    );
    unawaited(_persistAnswerAttempt(state));
  }

  Future<void> _persistAnswerAttempt(AppState state) async {
    final attempt = _saveAttempt;
    if (!mounted || _savingAnswer || attempt == null) return;
    _updateSession(() => _savingAnswer = true);
    final transitionWatch = Stopwatch()..start();
    try {
      attempt.submission ??= PracticeSessionSubmission(
        question: attempt.question,
        entry: attempt.current,
        remembered: attempt.remembered,
        quality: attempt.quality,
        objectiveCorrect: attempt.objectiveCorrect,
        adviceDecision: attempt.adviceDecision,
        suggestedReason: attempt.suggestedReason,
        createdAt: attempt.createdAt,
        weakReasonIds: attempt.weakReasonIds,
        addToWrongNotebook: attempt.addToWrongNotebook,
        addToTask: attempt.addToTask,
        recoveryView: _recoveryView(),
        questionType: _resolvedQuestionType.storageValue,
        contentSnapshotId: _isPinned
            ? _pinnedCheckpoint.contentSnapshot.id
            : null,
      );
      if (_isPinned) {
        await LearningPerformanceTrace.async(
          'pinned.answer_commit',
          () => _commitPinnedAttempt(attempt),
        );
        if (!mounted) return;
        await _advancePinnedQuestion(state);
        return;
      }
      await state.commitPracticeSessionAnswer(
        submission: attempt.submission!,
        title: attempt.title,
        words: attempt.words,
        recoveryContext: _currentRecoveryContext(),
      );
      if (!mounted) return;
      _publishCommittedAnswer(
        state,
        transitionWatch: transitionWatch,
        question: attempt.question,
        current: attempt.current,
        remembered: attempt.remembered,
        quality: attempt.quality,
        objectiveCorrect: attempt.objectiveCorrect,
        weakReasonIds: attempt.weakReasonIds,
        addToWrongNotebook: attempt.addToWrongNotebook,
      );
      _updateSession(() => _saveAttempt = null);
    } catch (error, stack) {
      _log.e(
        'practice',
        'practice answer save failed',
        error: error,
        stackTrace: stack,
      );
    } finally {
      if (mounted) _updateSession(() => _savingAnswer = false);
    }
  }

  void _publishCommittedAnswer(
    AppState state, {
    required Stopwatch transitionWatch,
    required PracticeQuestionIdentity question,
    required WordEntry current,
    required bool remembered,
    AnswerQuality? quality,
    bool? objectiveCorrect,
    required List<String> weakReasonIds,
    required bool addToWrongNotebook,
  }) {
    if (!mounted ||
        question != _currentQuestion ||
        !identical(current, _currentWord)) {
      return;
    }
    final stateWriteElapsedMs = transitionWatch.elapsedMilliseconds;
    var prepareElapsedMs = 0;
    final nextSnapshot = _sessionEngine.submitAnswer(
      question: question,
      remembered: remembered,
      quality: quality,
      objectiveCorrect: objectiveCorrect,
      weakReasonIds: remembered ? const [] : weakReasonIds,
    );
    final nextIndex = nextSnapshot.currentIndex;
    _updateSession(() {
      _questionRevision += 1;
      _revealed = false;
      _hintRevealed = _showHintsByDefault;
      _pendingAnswerFeedback = null;
    });

    if (nextIndex >= _sessionLength) {
      _logAnswerTransitionIfSlow(
        current: current,
        remembered: remembered,
        totalElapsedMs: transitionWatch.elapsedMilliseconds,
        stateWriteElapsedMs: stateWriteElapsedMs,
        prepareElapsedMs: prepareElapsedMs,
      );
      return;
    }
    final prepareWatch = Stopwatch()..start();
    _prepareCurrentQuestion();
    prepareElapsedMs = prepareWatch.elapsedMilliseconds;
    _logAnswerTransitionIfSlow(
      current: current,
      remembered: remembered,
      totalElapsedMs: transitionWatch.elapsedMilliseconds,
      stateWriteElapsedMs: stateWriteElapsedMs,
      prepareElapsedMs: prepareElapsedMs,
    );
  }

  Future<void> _continueObjectiveQuestion(
    AppState state,
    int questionRevision,
  ) async {
    if (!_objectiveAnswered || questionRevision != _questionRevision) {
      return;
    }
    final weakReason = switch (_resolvedQuestionType) {
      PracticeQuestionType.meaningChoice => 'meaning',
      PracticeQuestionType.spelling => 'spelling',
      PracticeQuestionType.flashcard || PracticeQuestionType.mixed => 'recall',
    };
    await _markResult(
      state,
      _objectiveCorrect,
      questionRevision: questionRevision,
      weakReasonIds: _objectiveCorrect
          ? const <String>[]
          : <String>[weakReason],
    );
  }
}

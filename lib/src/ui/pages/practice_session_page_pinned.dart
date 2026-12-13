part of 'practice_session_page.dart';

extension _PracticePinnedPage on _PracticeSessionPageState {
  Future<void> _preparePinnedPage() async {
    if (!mounted ||
        _preparingSession ||
        _saveAttempt != null ||
        _pinnedForkNavigated) {
      return;
    }
    final state = ref.read(appStateProvider);
    if (state.isDisposed || !state.isModuleEnabled(ModuleIds.practice)) return;
    _preparingSession = true;
    _updateSession(
      () => _preparationStatus = PracticePreparationStatus.loading,
    );
    try {
      _pinnedOpening ??= state.openPinnedPracticeSession(_sessionId);
      final controller = await _pinnedOpening!;
      if (!mounted) return;
      _pinnedController = controller;
      if (_pinnedFork != null) {
        await _openPinnedFork(state);
        return;
      }
      if (controller.checkpoint.status == 'paused') {
        await controller.resume();
      } else {
        await controller.prepare();
      }
      await _presentPinnedPage(state, controller);
    } catch (error, stack) {
      _pinnedPreparationFailed(error, stack);
    } finally {
      _preparingSession = false;
    }
  }

  Future<void> _advancePinnedQuestion(AppState state) async {
    final controller = _pinnedController!;
    // A completed round or a failed window read still uses the full
    // preparation path. Ordinary advances already have a ready controller.
    if (controller.phase == PinnedPracticePhase.ready) {
      _updateSession(() => _preparingNextPinnedQuestion = true);
      try {
        if (await _presentPinnedPage(state, controller, afterSave: true)) {
          return;
        }
      } catch (error, stack) {
        _pinnedPreparationFailed(error, stack, afterSave: true);
        return;
      }
    }
    _updateSession(_finishPinnedAnswer);
    _prepareCurrentQuestion();
  }

  Future<bool> _presentPinnedPage(
    AppState state,
    PinnedPracticeSessionController controller, {
    bool afterSave = false,
  }) async {
    while (_canPresentPinned(state)) {
      final language = state.uiLanguage;
      final requested = _questionType;
      final revision = _questionRevision;
      PinnedPracticeQuestion? question;
      if (_isCompleted) {
        await _loadPinnedResult(state);
      } else {
        question = await LearningPerformanceTrace.async(
          'pinned.prepare_question',
          () => state.preparePinnedPracticeQuestion(
            controller.checkpoint,
            requested,
          ),
        );
      }
      if (!_canPresentPinned(state)) return false;
      if (language != state.uiLanguage ||
          requested != _questionType ||
          revision != _questionRevision) {
        continue;
      }
      if (question != null &&
          (question.snapshotId != controller.checkpoint.contentSnapshot.id ||
              question.position != controller.checkpoint.cursor)) {
        throw StateError('Prepared question changed identity');
      }
      if (afterSave && _practiceScrollController.hasClients) {
        _practiceScrollController.jumpTo(0);
      }
      _updateSession(() {
        if (afterSave) _finishPinnedAnswer();
        _pinnedQuestion = question;
        _pinnedLanguage = language;
        _preparationStatus = PracticePreparationStatus.ready;
        _resetQuestionPresentation();
      });
      if (afterSave) {
        LearningPerformanceTrace.instant('pinned.question_published');
      }
      return true;
    }
    return false;
  }

  bool _canPresentPinned(AppState state) =>
      mounted && !state.isDisposed && state.isModuleEnabled(ModuleIds.practice);

  void _finishPinnedAnswer() {
    _preparingNextPinnedQuestion = false;
    _saveAttempt = null;
  }

  void _pinnedPreparationFailed(
    Object error,
    StackTrace stack, {
    bool afterSave = false,
  }) {
    _log.e(
      'practice',
      'Pinned question preparation failed',
      error: error,
      stackTrace: stack,
    );
    // Retrying a failed content read must not resubmit a durable answer.
    if (_pinnedController == null) _pinnedOpening = null;
    _updateSession(() {
      if (afterSave) _finishPinnedAnswer();
      _preparationStatus = PracticePreparationStatus.failed;
    });
  }

  Future<void> _commitPinnedAttempt(_PracticeSaveAttempt attempt) async {
    final controller = _pinnedController!;
    try {
      if (controller.pendingSubmission != null) {
        await controller.retrySubmission();
      } else {
        await controller.submit(attempt.submission!);
      }
    } catch (_) {
      // The answer is already durable if only loading the next content failed.
      // Clear the save UI and let the preparation retry perform reads only.
      if (controller.pendingSubmission != null ||
          controller.checkpoint.cursor <= attempt.question.index) {
        rethrow;
      }
    }
    if (controller.checkpoint.cursor <= attempt.question.index) {
      throw StateError('Pinned answer did not advance');
    }
  }

  Future<void> _closePinnedPage(AppState state) async {
    try {
      final controller = await _pinnedOpening;
      await controller?.close();
      if (!state.isDisposed && controller != null) {
        await state.setPracticeRecoveryStatus(
          controller.checkpoint.sessionId,
          'paused',
        );
      }
    } catch (error) {
      _log.e('practice', 'Pinned page close or pause failed', error: error);
    }
  }
}

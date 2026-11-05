part of 'practice_session_page.dart';

extension _PracticePageRecovery on _PracticeSessionPageState {
  void _restoreSavedSession(PracticeRecoveredSession saved) {
    _sessionEngine = DefaultPracticeSessionEngine.restore(saved.engineSnapshot);
    _sessionEngine.resume();
    _recoveryContext = saved.recoveryContext;
  }

  Map<String, Object?> _recoveryView() => PracticeSessionPreferences(
    defaultQuestionType: _questionType,
    autoAddWeakWordsToTask: _autoAddWeakWordsToTask,
    autoPlayPronunciation: _autoPlayPronunciation,
    showHintsByDefault: _showHintsByDefault,
    showAnswerFeedbackDialog: _answerFeedbackDialogEnabled,
  ).toJsonMap();

  PracticeRecoveryContext _currentRecoveryContext() {
    return _recoveryContext ??= PracticeRecoveryContext(
      sessionId: _sessionEngine.snapshot.sessionId,
      title: widget.title,
      subtitle: widget.subtitle,
      words: _sessionWords,
      shuffled: widget.shuffle,
      rotationKey: widget.rotationKey,
      rotationSource: widget.rotationSource?.name,
      rotationSourceCount: widget.rotationSourceCount,
      rotationBatchSize: widget.rotationBatchSize,
      rotationCursorAdvance: widget.rotationCursorAdvance,
    );
  }

  Future<void> _ensureInitialRecoverySave(AppState state) {
    if (_sessionWords.isEmpty) return Future.value();
    final context = _currentRecoveryContext();
    return _initialRecoverySave ??= state
        .preparePracticeRecovery(context, _recoveryView())
        .catchError((Object error) {
          if (identical(_recoveryContext, context)) _initialRecoverySave = null;
          throw error;
        });
  }

  void _queueInitialRecoverySave() {
    scheduleMicrotask(() => unawaited(_prepareSession()));
  }

  Future<void> _prepareSession() async {
    if (!mounted ||
        _preparingSession ||
        (_pendingQueueSource == null &&
            (_sessionWords.isEmpty || _isCompleted)) ||
        _preparationStatus == PracticePreparationStatus.ready) {
      return;
    }
    final state = ref.read(appStateProvider);
    if (!state.isModuleEnabled(ModuleIds.practice)) return;
    var sessionId = _sessionEngine.snapshot.sessionId;
    _preparingSession = true;
    _updatePreparationStatus(PracticePreparationStatus.loading);
    try {
      if (_pendingQueueSource case final source?) {
        final words = await source.snapshot();
        if (!mounted ||
            state.isDisposed ||
            !state.isModuleEnabled(ModuleIds.practice) ||
            sessionId != _sessionEngine.snapshot.sessionId) {
          return;
        }
        _startSessionEngine(words, shuffle: widget.shuffle);
        sessionId = _sessionEngine.snapshot.sessionId;
        _pendingQueueSource = null;
      }
      if (!_contentPrepared) {
        final policy = await ref.read(practiceContentPreparationProvider)(
          _sessionWords,
        );
        if (!mounted ||
            state.isDisposed ||
            !state.isModuleEnabled(ModuleIds.practice) ||
            sessionId != _sessionEngine.snapshot.sessionId) {
          return;
        }
        _contentPolicy = policy;
        _contentPrepared = true;
      }
      await _ensureInitialRecoverySave(state);
      if (!mounted ||
          state.isDisposed ||
          !state.isModuleEnabled(ModuleIds.practice) ||
          sessionId != _sessionEngine.snapshot.sessionId) {
        return;
      }
      _updatePreparationStatus(PracticePreparationStatus.ready);
    } catch (error, stack) {
      _log.e(
        'practice',
        'Initial session snapshot not confirmed',
        error: error,
        stackTrace: stack,
      );
      if (!mounted || sessionId != _sessionEngine.snapshot.sessionId) return;
      _updatePreparationStatus(
        error is UnsupportedError
            ? PracticePreparationStatus.unsupported
            : PracticePreparationStatus.failed,
      );
    } finally {
      _preparingSession = false;
    }
  }

  Future<void> _pausePreparedSession(
    AppState state,
    String sessionId,
    Future<void> preparation,
  ) async {
    // A route can leave while its first snapshot is still being saved. Pause
    // only after it exists; a rejected preparation must not open a writer again.
    try {
      await preparation;
    } catch (_) {
      return;
    }
    if (state.isDisposed) return;
    try {
      await state.setPracticeRecoveryStatus(sessionId, 'paused');
    } catch (error) {
      _log.e('practice', 'Session pause was not persisted', error: error);
    }
  }

  void _queueRecoveryViewSave(AppState state) {
    final id = _sessionEngine.snapshot.sessionId;
    final cursor = _index;
    final view = _recoveryView();
    unawaited(() async {
      try {
        await _ensureInitialRecoverySave(state);
        await state.updatePracticeRecoveryView(id, cursor, view);
      } catch (error) {
        // A queued old view must not overwrite the next committed question.
        _log.e(
          'practice',
          'Recovery preference update not confirmed',
          error: error,
        );
      }
    }());
  }
}

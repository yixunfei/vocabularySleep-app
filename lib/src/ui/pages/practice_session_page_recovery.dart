part of 'practice_session_page.dart';

extension _PracticePageRecovery on _PracticeSessionPageState {
  void _restoreSavedSession(PracticeRecoveredSession saved) {
    _sessionEngine = DefaultPracticeSessionEngine.restore(saved.engineSnapshot);
    _sessionEngine.resume();
    _recoveryContext = saved.recoveryContext;
    for (final answer in saved.answers) {
      final word = saved.words[answer.index];
      final bucket = answer.remembered ? _rememberedWords : _weakWords;
      if (bucket.every((entry) => !_isSameWord(entry, word))) bucket.add(word);
      if (answer.remembered) {
        _weakReasonIdsByWord.remove(_reasonKey(word));
      } else {
        _weakReasonIdsByWord[_reasonKey(word)] = answer.weakReasonIds.isEmpty
            ? const ['recall']
            : answer.weakReasonIds;
      }
    }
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
    // Persist before any answer, without counting a reviewed session. A failed
    // initial save is retried by the existing answer-save error/retry flow.
    scheduleMicrotask(() {
      if (!mounted || _sessionWords.isEmpty) return;
      final state = ref.read(appStateProvider);
      if (!state.isModuleEnabled(ModuleIds.practice)) return;
      unawaited(
        _ensureInitialRecoverySave(state).catchError((Object error) {
          _log.e(
            'practice',
            'Initial session snapshot not confirmed',
            error: error,
          );
        }),
      );
    });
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

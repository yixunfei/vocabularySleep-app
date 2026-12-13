part of 'practice_session_page.dart';

extension _PracticePinnedResult on _PracticeSessionPageState {
  Future<List<WordEntry>> _pinnedPreview(
    AppState state,
    PinnedPracticeSubset subset,
  ) async {
    var limit = _practiceResultWordPreviewSize;
    while (true) {
      try {
        return await state.readPinnedPracticeOutcomeEntries(
          _pinnedCheckpoint,
          subset,
          limit: limit,
        );
      } on PracticeContentPageLimitException {
        if (limit == 1) rethrow;
        limit ~/= 2;
      }
    }
  }

  Future<void> _loadPinnedResult(AppState state) async {
    final outcome = await state.readPinnedPracticeOutcome(_pinnedCheckpoint);
    final remembered = await _pinnedPreview(
      state,
      PinnedPracticeSubset.remembered,
    );
    final reinforce = await _pinnedPreview(
      state,
      PinnedPracticeSubset.reinforce,
    );
    if (!mounted) return;
    _pinnedOutcome = outcome;
    _pinnedRemembered = remembered;
    _pinnedReinforce = reinforce;
    _pinnedQuestion = null;
  }

  void _startPinnedFork(PinnedPracticeSubset subset, String title) {
    final state = ref.read(appStateProvider);
    if (_preparingSession ||
        _pinnedFork != null ||
        state.busy ||
        state.wordbookImportActive ||
        !ensureModuleRouteAccess(
          context,
          state: state,
          moduleId: ModuleIds.practice,
        )) {
      return;
    }
    _pinnedFork = (subset, title, const Uuid().v4());
    unawaited(_preparePinnedPage());
  }

  Future<void> _openPinnedFork(AppState state) async {
    final request = _pinnedFork!;
    final snapshot = await state.forkPinnedPracticeOutcome(
      _pinnedCheckpoint,
      request.$1,
      requestId: request.$3,
    );
    final definition = PracticeRecoveryContext.pinned(
      sessionId: request.$3,
      title: request.$2,
      contentSnapshot: snapshot,
      shuffled: false,
    );
    await state.preparePracticeRecovery(definition, _recoveryView());
    final checkpoint = await state.readPinnedPracticeRecovery(
      definition.sessionId,
    );
    if (!mounted ||
        state.isDisposed ||
        !state.isModuleEnabled(ModuleIds.practice)) {
      return;
    }
    _pinnedForkNavigated = true;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => PracticeSessionPage.pinned(checkpoint),
      ),
    );
  }
}

part of 'app_state.dart';

extension AppStateLexiconUpdate on AppState {
  Future<LexiconBookUpdatePreviewV2> previewLexiconBookUpdate(
    String source, {
    required int wordbookId,
  }) {
    final repository = _wordbookRepository;
    if (_disposed || repository is! LexiconUpdateRepository) {
      return Future.error(StateError('Canonical preview unavailable'));
    }
    return (repository as LexiconUpdateRepository).previewCanonicalBookUpdate(
      source,
      wordbookId: wordbookId,
    );
  }

  Future<LexiconBookUpdateV2> updateLexiconBook(
    String source, {
    required int wordbookId,
    required int expectedGeneration,
    required String requestId,
    String? expectedPackageId,
  }) => _withPracticeSubmissionBarrier(() async {
    final repository = _wordbookRepository;
    if (_disposed ||
        _busy ||
        lexiconMaintenanceActive ||
        wordbookImportActive ||
        repository is! LexiconUpdateRepository ||
        (repository as LexiconUpdateRepository).canonicalBookGeneration(
              wordbookId,
            ) ==
            null) {
      throw StateError('Canonical update unavailable during maintenance');
    }
    final selected = _selectedWordbook;
    _lexiconUpdateFocus = selected == null
        ? null
        : (selected.id, currentWord?.id, _loadedWordbookId == selected.id);
    _lexiconUpdateActive = true;
    // Retired IDs must not remain in a lazy list while the worker commits.
    _invalidateLexiconUpdateViews();
    _notifyStateChanged();
    try {
      _flushLegacyPracticeBeforeCommit();
      _pronunciationPreviewGeneration++;
      _playbackStore.playSessionId++;
      // Unlike the UI stop action, propagate a stop failure: content must not
      // change while the old playback resolver could still be running.
      await _playback.stop();
      if (_disposed) throw StateError('AppState disposed');
      _flushPlaybackProgressPersist();
      _clearPlaybackSession(notify: true);
      return await (repository as LexiconUpdateRepository).updateCanonicalBook(
        source,
        wordbookId: wordbookId,
        expectedGeneration: expectedGeneration,
        requestId: requestId,
        expectedPackageId: expectedPackageId,
      );
    } finally {
      _lexiconUpdateActive = false;
      final focus = _lexiconUpdateFocus;
      _lexiconUpdateFocus = null;
      if (!_disposed) {
        // A lost acknowledgement can still follow a committed update. Always
        // read current membership, including when replaying an old receipt.
        _invalidateLexiconUpdateViews();
        try {
          await _refreshLexiconUpdateSelection(focus);
        } finally {
          if (!_disposed) _notifyStateChanged();
        }
      }
    }
  });

  void _invalidateLexiconUpdateViews() {
    _wordbookLoadGeneration++;
    _wordbookSearchStore.cancel();
    _clearSelectedWordbookWords();
    _currentWordIndex = 0;
  }

  Future<void> _refreshLexiconUpdateSelection((int, int?, bool)? focus) async {
    final selectedId = _selectedWordbook?.id;
    _wordbooks = _wordbookRepository
        .getWordbooks()
        .map(_withLocalizedBuiltinName)
        .toList(growable: false);
    final selected =
        _wordbooks.where((b) => b.id == selectedId).firstOrNull ??
        _wordbooks.where((b) => !b.isSpecial && b.wordCount > 0).firstOrNull ??
        _wordbooks.firstOrNull;
    if (selected == null) {
      _selectedWordbook = null;
      return;
    }
    // The existing selection generation protects both load and search awaits
    // against a user switching books while this refresh is in progress.
    await _selectWordbookImpl(
      selected,
      focusWordId: focus?.$1 == selected.id ? focus?.$2 : null,
      forceLoad: focus != null && focus.$1 == selected.id && focus.$3,
    );
  }
}

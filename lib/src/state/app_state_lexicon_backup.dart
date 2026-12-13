part of 'app_state.dart';

extension AppStateLexiconBackup on AppState {
  Future<LexiconApplicationBackupV2> backupLexiconApplication(
    String outputRoot,
  ) => _withPracticeSubmissionBarrier(() async {
    final repository = _requireLexiconBackup();
    _lexiconBackupActive = true;
    _notifyStateChanged();
    try {
      await _prepareLexiconBackupSnapshot();
      return await repository.createPortableBackup(outputRoot);
    } finally {
      _lexiconBackupActive = false;
      if (!_disposed) _notifyStateChanged();
    }
  });

  Future<LexiconRestorePreviewV2> previewLexiconApplicationRestore(
    String source, {
    bool sessionBound = false,
  }) {
    final repository = _requireLexiconBackup();
    if (!repository.canRestoreOnRestart) {
      throw StateError('Runtime restart unavailable');
    }
    return repository.preparePortableRestore(
      source,
      sessionBound: sessionBound,
    );
  }

  Future<void> discardLexiconApplicationRestore(
    LexiconRestorePreviewV2 preview,
  ) async {
    // The page can release its candidate while the UI or app state is closing.
    final repository = _wordbookRepository as LexiconBackupRepository;
    await repository.discardPortableRestore(preview);
  }

  Future<void> confirmLexiconApplicationRestore(
    LexiconRestorePreviewV2 preview,
    String requestId,
  ) => _withPracticeSubmissionBarrier(() async {
    final repository = _requireLexiconBackup(allowPending: true);
    _lexiconBackupActive = true;
    _notifyStateChanged();
    try {
      await _prepareLexiconBackupSnapshot();
      await repository.confirmPortableRestore(preview, requestId);
    } finally {
      // A lost reply can follow a durable selection. The current process stays
      // on its old DB and must not expose actions after a confirmed restart.
      _lexiconRestartRequired = repository.hasPendingRestart;
      _lexiconBackupActive = false;
      if (!_disposed) _notifyStateChanged();
    }
  });

  LexiconBackupRepository _requireLexiconBackup({bool allowPending = false}) {
    final repository = _wordbookRepository;
    if (_disposed ||
        _busy ||
        _lexiconUpdateActive ||
        _lexiconBackupActive ||
        wordbookImportActive ||
        (!allowPending && _lexiconRestartRequired) ||
        repository is! LexiconBackupRepository) {
      throw StateError('Portable backup unavailable during maintenance');
    }
    return repository as LexiconBackupRepository;
  }

  Future<void> _prepareLexiconBackupSnapshot() async {
    // Already inside the submission barrier: do not call its public close API.
    await _practiceWriter?.close();
    _practiceWriter = null;
    _registeredPracticeSessions.clear();
    _registeredRecoveryContext = null;
    _flushLegacyPracticeBeforeCommit();
    _pronunciationPreviewGeneration++;
    _playbackStore.playSessionId++;
    await _playback.stop();
    _focusService.stop(saveProgress: true);
    _ambientSyncGeneration++;
    _ambientSyncDebounceTimer?.cancel();
    _ambientSyncDebounceTimer = null;
    await _ambient.stopAll();
    if (_disposed) {
      throw StateError('AppState disposed during backup');
    }
    // The general timer flush logs errors and retries later. A user-requested
    // backup must instead fail if current pending progress cannot be persisted.
    if (_playbackProgressPersistPending) {
      _persistPlaybackProgressNow();
      _playbackProgressPersistPending = false;
      _playbackProgressPersistTimer?.cancel();
      _playbackProgressPersistTimer = null;
    }
    _flushLegacyPracticeBeforeCommit();
    _clearPlaybackSession(notify: true);
  }
}

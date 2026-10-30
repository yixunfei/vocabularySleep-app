part of 'app_state.dart';

extension _AppStatePracticeCommit on AppState {
  Future<T> _withPracticeSubmissionBarrier<T>(
    Future<T> Function() action,
  ) async {
    while (_practiceSubmissionBarrier != null) {
      await _practiceSubmissionBarrier!.future;
    }
    final barrier = Completer<void>();
    _practiceSubmissionBarrier = barrier;
    try {
      return await action();
    } finally {
      _practiceSubmissionBarrier = null;
      barrier.complete();
      final deferred = List<VoidCallback>.of(_deferredPracticeMutations);
      _deferredPracticeMutations.clear();
      for (final mutation in deferred) {
        mutation();
      }
    }
  }

  bool _deferPracticeMutation(VoidCallback mutation) {
    if (_practiceSubmissionBarrier == null) return false;
    _deferredPracticeMutations.add(mutation);
    return true;
  }

  void _requirePracticeWriteIdle() {
    if (_practiceSubmissionBarrier != null) {
      throw StateError('A durable practice submission is in progress');
    }
  }

  Future<void> _commitDurablePracticeAnswer(
    PracticeSessionSubmission submission,
    String title,
    List<WordEntry> words,
  ) async {
    if (_disposed) throw StateError('AppState is disposed');
    final ids = words.map((entry) => entry.id).toList(growable: false);
    await _withPracticeSubmissionBarrier(() async {
      if (_disposed) throw StateError('AppState is disposed');
      if (_busy || wordbookImportActive) {
        throw StateError('Application data maintenance is active');
      }
      if (!_supportsAtomicPracticePersistence ||
          _practiceRepository is! DatabasePracticeRepository) {
        throw UnsupportedError(
          'Durable practice requires native atomic storage',
        );
      }
      _flushLegacyPracticeBeforeCommit();
      PracticeSessionWriter? writer;
      try {
        writer = _practiceWriter;
        if (writer == null) {
          final backup = await _maintenanceRepository.createSafetyBackup(
            reason: 'before_practice_ledger',
          );
          writer = await PracticeSessionWriter.open(
            path: _practiceRepository.databasePath,
            backupPath: backup,
          );
          _practiceWriter = writer;
        } else {
          await writer.acquire();
        }
        final signature = jsonEncode([title.trim(), ids]);
        final registered = _registeredPracticeSessions[submission.sessionId];
        if (registered != null && registered != signature) {
          throw StateError('Practice session metadata changed');
        }
        if (registered == null) {
          await writer.startSession(
            sessionId: submission.sessionId,
            title: title,
            wordIds: ids,
          );
          if (_registeredPracticeSessions.length >= 128) {
            _registeredPracticeSessions.clear();
          }
          _registeredPracticeSessions[submission.sessionId] = signature;
        }
        await writer.submit(submission);
      } finally {
        try {
          await writer?.release();
        } finally {
          if (writer?.isClosed == true) {
            _practiceWriter = null;
            _registeredPracticeSessions.clear();
          }
          // Read committed storage even after an acknowledgement error, before
          // a queued settings change may serialize a dashboard snapshot.
          if (writer != null) {
            _reloadCommittedPracticeProjection(submission.wordId);
          }
        }
      }
    });
  }

  void _flushLegacyPracticeBeforeCommit() {
    if (!_practiceDashboardLoaded &&
        _pendingPracticeMemoryEvents.isEmpty &&
        _pendingPracticeProgressByWordId.isEmpty &&
        !_practiceDashboardPersistPending) {
      _loadPracticeDashboard();
      _rememberedWords = _settings.loadRememberedWords();
    }
    if (_pendingPracticeMemoryEvents.isNotEmpty ||
        _pendingPracticeProgressByWordId.isNotEmpty ||
        _practiceDashboardPersistPending) {
      _persistAtomicPracticeBatch(
        _practiceRepository as AtomicPracticePersistence,
      );
    }
  }

  void _reloadCommittedPracticeProjection(int? wordId) {
    _loadPracticeDashboard();
    _rememberedWords = _settings.loadRememberedWords();
    if (!_disposed) {
      if (wordId != null && wordId > 0) {
        final progress = _practiceRepository.getWordMemoryProgressByWordIds([
          wordId,
        ])[wordId];
        if (progress == null) {
          _practiceStore.wordMemoryProgressByWordId.remove(wordId);
        } else {
          _practiceStore.wordMemoryProgressByWordId[wordId] = progress;
        }
        _rememberMemoryProgressIndex(wordId, progress);
        _practiceStore.markWordMemoryProgressChanged();
      }
      _notifyPracticeChanged();
    }
  }
}

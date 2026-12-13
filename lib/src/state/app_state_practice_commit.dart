part of 'app_state.dart';

extension _AppStatePracticeCommit on AppState {
  Future<T> _withPracticeSubmissionBarrier<T>(
    Future<T> Function() action,
  ) async {
    while (_practiceSubmissionBarrier != null) {
      await LearningPerformanceTrace.async(
        'barrier.wait',
        () => _practiceSubmissionBarrier!.future,
      );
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

  Future<PracticePinnedRecoveryCheckpoint?> _commitDurablePracticeAnswer(
    PracticeSessionSubmission submission,
    String title,
    List<WordEntry> words,
    PracticeRecoveryContext? recoveryContext,
  ) async {
    if (_disposed) throw StateError('AppState is disposed');
    final pinned = recoveryContext?.contentSnapshot != null;
    if (pinned && recoveryContext!.title.trim() != title.trim()) {
      throw StateError('Pinned practice session title changed');
    }
    final ids = pinned
        ? const <int?>[]
        : words.map((entry) => entry.id).toList(growable: false);
    return _withPracticeSubmissionBarrier(() async {
      if (_disposed) throw StateError('AppState is disposed');
      if (_busy || lexiconMaintenanceActive || wordbookImportActive) {
        throw StateError('Application data maintenance is active');
      }
      if (!_supportsAtomicPracticePersistence ||
          _practiceRepository is! DatabasePracticeRepository) {
        throw UnsupportedError(
          'Durable practice requires native atomic storage',
        );
      }
      LearningPerformanceTrace.sync(
        'legacy.flush',
        _flushLegacyPracticeBeforeCommit,
      );
      Map<String, Object?>? recoveryView;
      if (recoveryContext != null) {
        if (recoveryContext.sessionId != submission.sessionId) {
          throw StateError('Recovery/answer session mismatch');
        }
        final input = jsonDecode(submission.payload) as Map;
        recoveryView = (input['recoveryView'] as Map).cast<String, Object?>();
      }
      PracticeSessionWriter? writer;
      var releaseOnCaller = true;
      try {
        final registeredWriter = _practiceWriter;
        if (pinned &&
            identical(_registeredRecoveryContext, recoveryContext) &&
            registeredWriter != null &&
            !registeredWriter.isClosed) {
          writer = registeredWriter;
          releaseOnCaller = false;
          final (result, outboxFailure) = await LearningPerformanceTrace.async(
            'submit.with_lease',
            () => registeredWriter.submitWithLease(submission),
          );
          if (outboxFailure case (final error, final stack)) {
            _logTaskOutboxFailure(
              PracticeWriterException(error),
              StackTrace.fromString(stack),
            );
          }
          return _validatedPinnedCheckpoint(result, recoveryContext!);
        }
        writer = await LearningPerformanceTrace.async(
          'writer.acquire',
          _acquirePracticeWriter,
        );
        if (recoveryContext != null) {
          await _registerRecoveryContext(
            writer!,
            recoveryContext,
            recoveryView!,
          );
        }
        if (!pinned) {
          final signature = jsonEncode([title.trim(), ids]);
          final registered = _registeredPracticeSessions[submission.sessionId];
          if (registered != null && registered != signature) {
            throw StateError('Practice session metadata changed');
          }
          if (registered == null) {
            await writer!.startSession(
              sessionId: submission.sessionId,
              title: title,
              wordIds: ids,
            );
            if (_registeredPracticeSessions.length >= 128) {
              _registeredPracticeSessions.clear();
              _registeredRecoveryContext = null;
            }
            _registeredPracticeSessions[submission.sessionId] = signature;
          }
        }
        final result = await LearningPerformanceTrace.async(
          'submit.roundtrip',
          () => writer!.submit(submission),
        );
        try {
          await LearningPerformanceTrace.async(
            'tasks.drain',
            () => _drainPracticeTasks(writer!),
          );
        } catch (error, stack) {
          _logTaskOutboxFailure(error, stack);
        }
        if (!pinned) return null;
        return _validatedPinnedCheckpoint(result, recoveryContext!);
      } finally {
        try {
          if (releaseOnCaller && writer != null) {
            await LearningPerformanceTrace.async(
              'writer.release',
              writer.release,
            );
          }
        } finally {
          if (writer?.isClosed == true) {
            _practiceWriter = null;
            _registeredPracticeSessions.clear();
            _registeredRecoveryContext = null;
          }
          // Read committed storage even after an acknowledgement error, before
          // a queued settings change may serialize a dashboard snapshot.
          if (writer != null) {
            LearningPerformanceTrace.sync(
              'publish.tasks',
              _reloadCommittedTaskProjection,
            );
            LearningPerformanceTrace.sync(
              'publish.practice',
              () => _reloadCommittedPracticeProjection(submission.wordId),
            );
          }
        }
      }
    });
  }

  PracticePinnedRecoveryCheckpoint _validatedPinnedCheckpoint(
    Map<String, Object?> result,
    PracticeRecoveryContext context,
  ) {
    final checkpoint = result['pinnedCheckpoint'];
    if (checkpoint is! PracticePinnedRecoveryCheckpoint ||
        checkpoint.context.definition != context.definition) {
      throw StateError('Missing or mismatched committed pinned checkpoint');
    }
    return checkpoint;
  }

  void _logTaskOutboxFailure(Object error, StackTrace stack) => _log.e(
    'practice',
    'Task outbox retained for retry',
    error: error,
    stackTrace: stack,
  );

  Future<PracticeSessionWriter> _acquirePracticeWriter() async {
    final existing = _practiceWriter;
    if (existing != null && !existing.isClosed) {
      await existing.acquire();
      return existing;
    }
    if (existing != null) {
      try {
        await existing.close();
      } catch (error) {
        _log.e(
          'practice',
          'Previous worker cleanup requires verified recovery',
          error: error,
        );
      }
      _practiceWriter = null;
      _registeredPracticeSessions.clear();
      _registeredRecoveryContext = null;
    }
    (_practiceRepository as DatabasePracticeRepository)
        .recoverIdlePracticeOwnership();
    final backup = await LearningPerformanceTrace.async(
      'cold.backup',
      () => _maintenanceRepository.createSafetyBackup(
        reason: 'before_practice_ledger',
      ),
    );
    final writer = await LearningPerformanceTrace.async(
      'cold.worker_open',
      () => PracticeSessionWriter.open(
        path: _practiceRepository.databasePath,
        backupPath: backup,
      ),
    );
    _practiceWriter = writer;
    return writer;
  }

  Future<void> _drainPracticeTasks(PracticeSessionWriter writer) async {
    while (await writer.consumeTaskOutbox() == 64) {
      // Yield between bounded transactions; the AppState barrier remains held.
    }
  }

  void _reloadCommittedTaskProjection() {
    final next = _settings.loadStringSet('taskWords');
    final changed = !setEquals(next, _taskWords);
    _taskWords = next;
    if (_disposed) return;
    final books = _wordbookRepository.getWordbooks();
    final task = books.where((book) => book.path == 'builtin:task').firstOrNull;
    final previous = _wordbooks
        .where((book) => book.path == 'builtin:task')
        .firstOrNull;
    final metadataChanged =
        task?.id != previous?.id ||
        task?.name != previous?.name ||
        task?.path != previous?.path ||
        task?.wordCount != previous?.wordCount ||
        task?.createdAt != previous?.createdAt ||
        task?.schemaVersion != previous?.schemaVersion ||
        task?.metadataJson != previous?.metadataJson;
    if (task != null) {
      if (_selectedWordbook?.id == task.id) _selectedWordbook = task;
      if (metadataChanged) {
        _wordbooks = _wordbooks
            .map((book) => book.id == task.id ? task : book)
            .toList();
      }
      if (changed) _refreshSelectedSpecialWordbook(task);
    }
    // Ordinary answers publish on practiceRevision only. Keep the global
    // channel for actual task membership/book changes (including metadata).
    if (changed || metadataChanged) _notifyStateChanged();
  }

  bool get _taskMutationNeedsRetry =>
      _practiceSubmissionBarrier != null ||
      (_practiceRepository is DatabasePracticeRepository &&
          _practiceRepository.hasPendingPracticeTasks);

  Future<bool> _prepareTaskMutation() async {
    try {
      await waitForPracticeSubmission();
      if (_practiceRepository is DatabasePracticeRepository &&
          _practiceRepository.hasPendingPracticeTasks) {
        await _recoverPracticeTasks();
      }
      return !_disposed;
    } catch (error, stack) {
      _log.e(
        'practice',
        'Task mutation blocked by pending intents',
        error: error,
        stackTrace: stack,
      );
      _setMessage('errorTaskOperationFailed', params: {'error': error});
      _notifyStateChanged();
      return false;
    }
  }

  Future<void> _recoverPracticeTasks() async {
    await _withPracticeSubmissionBarrier(() async {
      if (_practiceRepository is! DatabasePracticeRepository ||
          !_practiceRepository.hasPendingPracticeTasks) {
        return;
      }
      LearningPerformanceTrace.sync(
        'legacy.flush',
        _flushLegacyPracticeBeforeCommit,
      );
      PracticeSessionWriter? writer;
      try {
        writer = await LearningPerformanceTrace.async(
          'writer.acquire',
          _acquirePracticeWriter,
        );
        await _drainPracticeTasks(writer!);
      } finally {
        await writer?.release();
        if (writer != null) _reloadCommittedTaskProjection();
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

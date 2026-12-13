part of 'app_state.dart';

/// Opt-in historical content, separate from capture of new fixed snapshots.
extension AppStatePinnedPractice on AppState {
  PinnedPracticeLaunchCursor previewPinnedPracticeLaunchCursor({
    required String cursorKey,
    required List<WordEntry> sourceWords,
    PracticeRoundStartMode? startMode,
    WordEntry? anchorWord,
  }) {
    _requirePracticeWriteIdle();
    if (cursorKey.trim().isEmpty || sourceWords.isEmpty) {
      throw ArgumentError('Pinned launch requires a nonempty scope and key');
    }
    return PinnedPracticeLaunchCursor(
      expectedCursor: _practiceStore.launchCursors[cursorKey.trim()] ?? 0,
      startIndex: _previewPracticeBatchStartIndexImpl(
        cursorKey: cursorKey,
        sourceWords: sourceWords,
        startMode: startMode,
        anchorWord: anchorWord,
      ),
    );
  }

  Future<PracticePinnedRecoveryCheckpoint> launchPinnedPracticeSession({
    required PracticeRecoveryContext context,
    required Map<String, Object?> view,
    PinnedPracticeLaunchCursor? rotation,
    bool Function()? isCurrent,
  }) {
    _pinnedContentReader();
    return _withRecoveryWriter((writer) async {
      // Recheck after waiting for an earlier write and acquiring the writer.
      if (_disposed || isCurrent?.call() == false) {
        throw StateError('Pinned launch source is no longer current');
      }
      try {
        return await writer.launchPinnedPractice(
          context,
          view,
          rotation: rotation,
        );
      } finally {
        _publishPinnedLaunch();
      }
    });
  }

  void _publishPinnedLaunch() {
    // A lost acknowledgement may still have committed. Publish before
    // deferred preference changes are allowed to serialize a dashboard.
    _practiceStore.launchCursors = _settings
        .loadPracticeDashboard()
        .launchCursors;
    if (!_disposed) _notifyPracticeChanged();
  }

  /// Caller compares snapshot/position with its current controller after await.
  Future<PinnedPracticeQuestion> preparePinnedPracticeQuestion(
    PracticePinnedRecoveryCheckpoint checkpoint,
    PracticeQuestionType requested,
  ) => _pinnedContentReader().preparePracticeQuestion(
    checkpoint.contentSnapshot.id,
    checkpoint.cursor,
    requested,
  );
  Future<PinnedPracticeOutcome> readPinnedPracticeOutcome(
    PracticePinnedRecoveryCheckpoint checkpoint,
  ) => _withRecoveryWriter((writer) => writer.readPinnedOutcome(checkpoint));

  Future<List<WordEntry>> readPinnedPracticeOutcomeEntries(
    PracticePinnedRecoveryCheckpoint checkpoint,
    PinnedPracticeSubset subset, {
    int offset = 0,
    int limit = 20,
  }) async {
    final repository = _pinnedContentReader();
    final positions = await _withRecoveryWriter(
      (writer) => writer.readPinnedOutcomePositions(
        checkpoint,
        subset,
        offset: offset,
        limit: limit,
      ),
    );
    if (_disposed) throw StateError('AppState is disposed');
    return _readPinnedOutcomeWords(
      repository,
      checkpoint.contentSnapshot.id,
      positions,
    );
  }

  Future<LexiconPracticeContentSnapshotV2> forkPinnedPracticeOutcome(
    PracticePinnedRecoveryCheckpoint checkpoint,
    PinnedPracticeSubset subset, {
    required String requestId,
  }) => _withRecoveryWriter(
    (writer) =>
        writer.forkPinnedOutcome(checkpoint, subset, requestId: requestId),
  );

  Future<List<(int, WordEntry)>> readPinnedReadingEntries(
    PracticePinnedRecoveryCheckpoint checkpoint,
    PinnedPracticeSubset subset, {
    required int offset,
    required int limit,
  }) async {
    final repository = _pinnedContentReader();
    final positions = await _withRecoveryWriter(
      (writer) => writer.readPinnedOutcomePositions(
        checkpoint,
        subset,
        offset: offset,
        limit: limit,
        confirmedUnique: true,
      ),
    );
    if (_disposed) throw StateError('AppState is disposed');
    final entries = await _readPinnedOutcomeWords(
      repository,
      checkpoint.contentSnapshot.id,
      positions,
    );
    return [
      for (final (index, position) in positions.indexed)
        (position, entries[index]),
    ];
  }

  Future<List<WordEntry>> _readPinnedOutcomeWords(
    PinnedPracticeContentReader repository,
    String snapshotId,
    List<int> positions,
  ) async {
    if (positions.isEmpty) return const [];
    try {
      final entries = await repository.readPracticeContentPositions(
        snapshotId,
        positions,
      );
      if (entries.length != positions.length) {
        throw StateError('Incomplete practice outcome page');
      }
      return entries;
    } on PracticeContentPageLimitException {
      if (positions.length <= 1) rethrow;
      final half = positions.length ~/ 2;
      return [
        ...await _readPinnedOutcomeWords(
          repository,
          snapshotId,
          positions.sublist(0, half),
        ),
        ...await _readPinnedOutcomeWords(
          repository,
          snapshotId,
          positions.sublist(half),
        ),
      ];
    }
  }

  PinnedPracticeContentReader _pinnedContentReader() {
    if (_disposed || lexiconMaintenanceActive) {
      throw StateError('Practice unavailable during maintenance');
    }
    final repository = _wordbookRepository;
    if (repository is! PinnedPracticeContentReader) {
      throw UnsupportedError(
        'Pinned practice requires a historical content reader',
      );
    }
    return repository as PinnedPracticeContentReader;
  }

  Future<LexiconPracticeContentSnapshotV2> capturePinnedPracticeContent({
    required int wordbookId,
    required List<int> orderedIds,
    String? requestId,
    PracticeContentScopeV2 scope = PracticeContentScopeV2.wordbook,
  }) {
    final ids = List<int>.unmodifiable(orderedIds);
    return _withPracticeSubmissionBarrier(
      () => _capturePinnedContent(
        wordbookId: wordbookId,
        orderedIds: ids,
        requestId: requestId,
        scope: scope,
      ),
    );
  }

  Future<LexiconPracticeContentSnapshotV2> _capturePinnedContent({
    required int wordbookId,
    required List<int> orderedIds,
    required String? requestId,
    required PracticeContentScopeV2 scope,
  }) {
    final repository = _pinnedContentReader();
    if (repository is! PinnedPracticeContentRepository) {
      throw UnsupportedError('New pinned content capture unavailable');
    }
    return repository.capturePracticeContent(
      wordbookId: wordbookId,
      orderedIds: orderedIds,
      requestId: requestId,
      scope: scope,
    );
  }

  Future<PinnedPracticeSessionController> startPinnedPracticeSession({
    required PracticeRecoveryContext context,
    required Map<String, Object?> view,
    int pageSize = 8,
  }) async {
    _pinnedContentReader();
    if (context.contentSnapshot == null) {
      throw ArgumentError('Pinned context required');
    }
    RangeError.checkValueInInterval(pageSize, 1, 60, 'pageSize');
    await preparePracticeRecovery(context, view);
    return openPinnedPracticeSession(context.sessionId, pageSize: pageSize);
  }

  Future<PinnedPracticeSessionController> openPinnedPracticeSession(
    String id, {
    int pageSize = 8,
  }) async {
    final repository = _pinnedContentReader();
    RangeError.checkValueInInterval(pageSize, 1, 60, 'pageSize');
    final checkpoint = await readPinnedPracticeRecovery(id);
    if (_disposed) throw StateError('AppState is disposed');
    // Return before content loading so a page can retain and retry failed reads.
    return PinnedPracticeSessionController(
      checkpoint: checkpoint,
      pageSize: pageSize,
      readPage: repository.readPracticeContent,
      refresh: () => readPinnedPracticeRecovery(id),
      commit: (submission) async => (await _commitDurablePracticeAnswer(
        submission,
        checkpoint.context.title,
        const [],
        checkpoint.context,
      ))!,
      setStatus: (status) async {
        await setPracticeRecoveryStatus(id, status);
        return readPinnedPracticeRecovery(id);
      },
      saveView: (cursor, view) async {
        await updatePracticeRecoveryView(id, cursor, view);
        return readPinnedPracticeRecovery(id);
      },
    );
  }
}

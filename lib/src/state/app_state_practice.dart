part of 'app_state.dart';

const int _practiceDashboardPersistWarnThresholdMs = 80;
const int _practiceAnswerWriteWarnThresholdMs = 120;

extension _AppStatePractice on AppState {
  void _updatePracticeSessionPreferencesImpl({
    bool? autoAddWeakWordsToTask,
    bool? autoPlayPronunciation,
    bool? showHintsByDefault,
    bool? showAnswerFeedbackDialog,
    PracticeQuestionType? defaultQuestionType,
  }) {
    if (_deferPracticeMutation(
      () => _updatePracticeSessionPreferencesImpl(
        autoAddWeakWordsToTask: autoAddWeakWordsToTask,
        autoPlayPronunciation: autoPlayPronunciation,
        showHintsByDefault: showHintsByDefault,
        showAnswerFeedbackDialog: showAnswerFeedbackDialog,
        defaultQuestionType: defaultQuestionType,
      ),
    )) {
      return;
    }
    final nextAutoAdd =
        autoAddWeakWordsToTask ?? _practiceStore.autoAddWeakWordsToTask;
    final nextAutoPlay =
        autoPlayPronunciation ?? _practiceStore.autoPlayPronunciation;
    final nextShowHints =
        showHintsByDefault ?? _practiceStore.showHintsByDefault;
    final nextShowAnswerFeedbackDialog =
        showAnswerFeedbackDialog ?? _practiceStore.showAnswerFeedbackDialog;
    final nextQuestionType =
        defaultQuestionType ?? _practiceStore.defaultQuestionType;
    final changed =
        nextAutoAdd != _practiceStore.autoAddWeakWordsToTask ||
        nextAutoPlay != _practiceStore.autoPlayPronunciation ||
        nextShowHints != _practiceStore.showHintsByDefault ||
        nextShowAnswerFeedbackDialog !=
            _practiceStore.showAnswerFeedbackDialog ||
        nextQuestionType != _practiceStore.defaultQuestionType;
    if (!changed) {
      return;
    }
    _practiceStore.autoAddWeakWordsToTask = nextAutoAdd;
    _practiceStore.autoPlayPronunciation = nextAutoPlay;
    _practiceStore.showHintsByDefault = nextShowHints;
    _practiceStore.showAnswerFeedbackDialog = nextShowAnswerFeedbackDialog;
    _practiceStore.defaultQuestionType = nextQuestionType;
    _persistPracticeDashboard();
    _notifyPracticeChanged();
  }

  bool _dismissPracticeWeakWordImpl(WordEntry entry) {
    final key = _practiceTrackingKeyForEntry(entry);
    if (key.isEmpty) {
      return false;
    }
    return _removePracticeWeakKeys(<String>{key}) > 0;
  }

  int _dismissPracticeWeakWordsImpl(Iterable<WordEntry> entries) {
    _requirePracticeWriteIdle();
    final keys = entries
        .map(_practiceTrackingKeyForEntry)
        .where((item) => item.isNotEmpty)
        .toSet();
    return _removePracticeWeakKeys(keys);
  }

  Future<int> _addPracticeWordsToTaskImpl(Iterable<WordEntry> entries) async {
    final uniqueEntries = _dedupePracticeEntries(entries);
    var added = 0;
    for (final entry in uniqueEntries) {
      if (isTaskEntry(entry)) {
        continue;
      }
      if (await _changeTaskWord(entry, addOnly: true)) added += 1;
    }
    return added;
  }

  Future<int> _addPracticeWordsToFavoritesImpl(
    Iterable<WordEntry> entries,
  ) async {
    final uniqueEntries = _dedupePracticeEntries(entries);
    var added = 0;
    for (final entry in uniqueEntries) {
      if (isFavoriteEntry(entry)) {
        continue;
      }
      await toggleFavorite(entry);
      if (isFavoriteEntry(entry)) added += 1;
    }
    return added;
  }

  int _clearPracticeWeakWordsImpl({bool masteredOnly = false}) {
    if (_practiceStore.weakWords.isEmpty) {
      return 0;
    }
    if (!masteredOnly) {
      return _removePracticeWeakKeys(
        _practiceStore.weakWords
            .map(_normalizeTrackedWord)
            .where((item) => item.isNotEmpty)
            .toSet(),
      );
    }

    final now = DateTime.now();
    final rememberedKeys = <String>{
      ..._rememberedWords,
      ..._practiceStore.rememberedWords
          .map(_normalizeTrackedWord)
          .where((item) => item.isNotEmpty),
    };
    final removableKeys = <String>{};
    for (final entry in practiceWrongNotebookEntries) {
      final key = _practiceTrackingKeyForEntry(entry);
      if (key.isEmpty) {
        continue;
      }
      if (rememberedKeys.contains(key)) {
        removableKeys.add(key);
        continue;
      }
      if (_isStablePracticeProgress(memoryProgressForWordEntry(entry), now)) {
        removableKeys.add(key);
      }
    }
    return _removePracticeWeakKeys(removableKeys);
  }

  void _recordPracticeSessionImpl({
    required String title,
    required int total,
    required int remembered,
    required List<String> rememberedWords,
    required List<String> weakWords,
    List<WordEntry>? rememberedEntries,
    List<WordEntry>? weakEntries,
    Map<String, List<String>> weakReasonIdsByWord =
        const <String, List<String>>{},
  }) {
    _requirePracticeWriteIdle();
    final safeTotal = total < 0 ? 0 : total;
    final safeRemembered = remembered.clamp(0, safeTotal).toInt();
    if (safeTotal <= 0) return;

    _ensurePracticeDate();
    _practiceStore.todaySessions += 1;
    _practiceStore.todayReviewed += safeTotal;
    _practiceStore.todayRemembered += safeRemembered;
    _practiceStore.totalSessions += 1;
    _practiceStore.totalReviewed += safeTotal;
    _practiceStore.totalRemembered += safeRemembered;
    _practiceStore.lastSessionTitle = title.trim();
    final resolvedRememberedEntries = _resolveTrackedPracticeEntries(
      preferredEntries: rememberedEntries,
      fallbackWords: _normalizePracticeWords(rememberedWords),
    );
    final resolvedWeakEntries = _resolveTrackedPracticeEntries(
      preferredEntries: weakEntries,
      fallbackWords: _normalizePracticeWords(weakWords),
    );
    final normalizedRememberedWords = resolvedRememberedEntries.isNotEmpty
        ? _trackingKeysFromEntries(resolvedRememberedEntries)
        : _normalizePracticeTrackingKeys(rememberedWords);
    final normalizedWeakWords =
        (resolvedWeakEntries.isNotEmpty
                ? _trackingKeysFromEntries(resolvedWeakEntries)
                : _normalizePracticeTrackingKeys(weakWords))
            .where((word) => !normalizedRememberedWords.contains(word))
            .toList();
    final rememberedSet = normalizedRememberedWords.toSet();
    final weakSet = normalizedWeakWords.toSet();
    final normalizedWeakReasonsByWord = _normalizePracticeWeakReasonMap(
      weakReasonIdsByWord,
      normalizedWeakWords,
      preferredEntries: resolvedWeakEntries,
    );
    _updateRememberedWordsStatus(
      rememberedWords: normalizedRememberedWords,
      weakWords: normalizedWeakWords,
    );

    _practiceStore.rememberedWords = _mergePracticeWords(
      primary: normalizedRememberedWords,
      existing: _practiceStore.rememberedWords,
      excluded: weakSet,
    );
    _practiceStore.weakWords = _mergePracticeWords(
      primary: normalizedWeakWords,
      existing: _practiceStore.weakWords,
      excluded: rememberedSet,
    );
    _cachePracticeTrackedEntries(
      rememberedEntries: resolvedRememberedEntries,
      weakEntries: resolvedWeakEntries,
    );
    _updatePracticeWeakReasonMap(
      rememberedWords: normalizedRememberedWords,
      weakWords: normalizedWeakWords,
      weakReasonsByWord: normalizedWeakReasonsByWord,
    );
    _updateWordMemoryProgress(
      rememberedEntries: resolvedRememberedEntries,
      weakEntries: resolvedWeakEntries,
    );
    _appendPracticeSessionHistory(
      title: title,
      total: safeTotal,
      remembered: safeRemembered,
      weakReasonIdsByWord: normalizedWeakReasonsByWord,
    );
    _persistPracticeDashboard();
    _notifyPracticeChanged();
  }

  void _startPracticeSessionImpl({required String title}) {
    _requirePracticeWriteIdle();
    _ensurePracticeDate();
    _practiceStore.todaySessions += 1;
    _practiceStore.totalSessions += 1;
    _practiceStore.lastSessionTitle = title.trim();
    _persistPracticeDashboard();
  }

  void _recordPracticeAnswerImpl({
    required WordEntry entry,
    required bool remembered,
    List<String> weakReasonIds = const <String>[],
    bool addToWrongNotebook = true,
    String? sessionTitle,
  }) {
    _requirePracticeWriteIdle();
    final writeWatch = Stopwatch()..start();
    final draft = PracticeAnswerDraft.prepare(
      before: _practiceDashboardSnapshot(includeTrackedEntries: false),
      trackedEntriesByWord: _practiceStore.trackedEntriesByWord,
      rememberedWords: _rememberedWords,
      entry: entry,
      remembered: remembered,
      addToWrongNotebook: addToWrongNotebook,
      weakReasonIds: weakReasonIds,
      previousProgress: _practiceStore.wordMemoryProgressByWordId[entry.id],
      now: DateTime.now(),
    );
    // Legacy publication order retained until the atomic executor is connected.
    final next = draft.dashboard;
    _practiceStore.dateKey = next.date;
    _practiceStore.todaySessions = next.todaySessions;
    _practiceStore.todayReviewed = next.todayReviewed;
    _practiceStore.todayRemembered = next.todayRemembered;
    _practiceStore.totalReviewed = next.totalReviewed;
    _practiceStore.totalRemembered = next.totalRemembered;
    _practiceStore.rememberedWords = next.rememberedWords;
    _practiceStore.weakWords = next.weakWords;
    _practiceStore.weakWordReasons = Map.of(next.weakReasonIdsByWord);
    _practiceStore.trackedEntriesByWord
      ..clear()
      ..addAll(draft.trackedEntriesByWord);
    if (!setEquals(_rememberedWords, draft.rememberedWords)) {
      _rememberedWords = Set.of(draft.rememberedWords);
      if (!_supportsAtomicPracticePersistence) {
        _settings.saveRememberedWords(_rememberedWords);
      }
    }
    final progress = draft.progress;
    if (progress != null) {
      _queuePracticeMemoryProgress(progress);
      _practiceStore.wordMemoryProgressByWordId[progress.wordId] = progress;
      _rememberMemoryProgressIndex(progress.wordId, progress);
      _practiceStore.markWordMemoryProgressChanged();
    }
    final wordId = entry.id;
    if (wordId != null && wordId > 0) {
      _queuePracticeMemoryEvent(
        wordId: wordId,
        eventKind: remembered ? 'remembered' : 'weak',
        quality: remembered ? 4 : 1,
        weakReasonIds: remembered ? const <String>[] : draft.weakReasonIds,
        sessionTitle: sessionTitle ?? _practiceStore.lastSessionTitle,
        createdAt: draft.createdAt,
      );
    }
    _prunePracticeTrackedEntries();
    _prunePracticeWeakReasons();
    _persistPracticeDashboard(immediate: false);
    if (writeWatch.elapsedMilliseconds >= _practiceAnswerWriteWarnThresholdMs) {
      _log.w(
        'practice',
        'recordPracticeAnswer slow',
        data: <String, Object?>{
          'word': entry.word,
          'remembered': remembered,
          'addToWrongNotebook': addToWrongNotebook,
          'elapsedMs': writeWatch.elapsedMilliseconds,
          'trackedEntries': _practiceStore.trackedEntriesByWord.length,
          'history': _practiceStore.sessionHistory.length,
          'rememberedWords': _practiceStore.rememberedWords.length,
          'weakWords': _practiceStore.weakWords.length,
        },
      );
    }
    // The active session owns its visible state locally. Defer dashboard
    // invalidation until the session finishes or its route is closed.
  }

  void _finishPracticeSessionImpl({
    required String title,
    required int total,
    required int remembered,
    Map<String, List<String>> weakReasonIdsByWord =
        const <String, List<String>>{},
  }) {
    _requirePracticeWriteIdle();
    final safeTotal = total < 0 ? 0 : total;
    if (safeTotal <= 0) {
      return;
    }
    _flushPracticeAnswerPersistence();
    _practiceStore.lastSessionTitle = title.trim();
    _appendPracticeSessionHistory(
      title: title,
      total: safeTotal,
      remembered: remembered.clamp(0, safeTotal).toInt(),
      weakReasonIdsByWord: _normalizePracticeWeakReasonMap(
        weakReasonIdsByWord,
        weakReasonIdsByWord.keys.toList(growable: false),
      ),
    );
    _persistPracticeDashboard(immediate: true);
    _notifyPracticeChanged();
  }

  void _updatePracticeRoundSettingsImpl({
    PracticeRoundSource? source,
    PracticeRoundStartMode? startMode,
    int? roundSize,
    bool? shuffle,
    bool? collapsed,
  }) {
    if (_deferPracticeMutation(
      () => _updatePracticeRoundSettingsImpl(
        source: source,
        startMode: startMode,
        roundSize: roundSize,
        shuffle: shuffle,
        collapsed: collapsed,
      ),
    )) {
      return;
    }
    final nextSettings = _practiceStore.roundSettings.copyWith(
      source: source,
      startMode: startMode,
      roundSize: roundSize,
      shuffle: shuffle,
      collapsed: collapsed,
    );
    if (nextSettings.source == _practiceStore.roundSettings.source &&
        nextSettings.startMode == _practiceStore.roundSettings.startMode &&
        nextSettings.roundSize == _practiceStore.roundSettings.roundSize &&
        nextSettings.shuffle == _practiceStore.roundSettings.shuffle &&
        nextSettings.collapsed == _practiceStore.roundSettings.collapsed) {
      return;
    }
    _practiceStore.roundSettings = nextSettings;
    _persistPracticeDashboard();
    _notifyPracticeChanged();
  }

  int _previewPracticeBatchStartIndexImpl({
    required String cursorKey,
    required List<WordEntry> sourceWords,
    PracticeRoundStartMode? startMode,
    WordEntry? anchorWord,
  }) {
    if (sourceWords.isEmpty) {
      return 0;
    }
    final resolvedStartMode =
        startMode ?? _practiceStore.roundSettings.startMode;
    return switch (resolvedStartMode) {
      PracticeRoundStartMode.fromStart => 0,
      PracticeRoundStartMode.currentWord => math.max(
        0,
        _indexOfWordEntry(sourceWords, anchorWord ?? sourceWords.first),
      ),
      PracticeRoundStartMode.resumeCursor =>
        cursorKey.trim().isEmpty
            ? 0
            : (_practiceStore.launchCursors[cursorKey.trim()] ?? 0) %
                  sourceWords.length,
    };
  }

  List<WordEntry> _beginPracticeBatchImpl({
    required String cursorKey,
    required List<WordEntry> sourceWords,
    required int batchSize,
    WordEntry? anchorWord,
    int? cursorAdvance,
  }) {
    _requirePracticeWriteIdle();
    if (sourceWords.isEmpty || batchSize <= 0) {
      return const <WordEntry>[];
    }

    final safeBatchSize = math.min(batchSize, sourceWords.length);
    final safeCursorAdvance = math.min(
      sourceWords.length,
      math.max(cursorAdvance ?? safeBatchSize, 1),
    );
    final normalizedKey = cursorKey.trim();
    final anchorIndex = anchorWord == null
        ? -1
        : _indexOfWordEntry(sourceWords, anchorWord);
    final storedCursor = normalizedKey.isEmpty
        ? 0
        : (_practiceStore.launchCursors[normalizedKey] ?? 0) %
              sourceWords.length;
    final startIndex = anchorIndex >= 0 ? anchorIndex : storedCursor;
    final batch = <WordEntry>[];
    for (var offset = 0; offset < safeBatchSize; offset += 1) {
      final index = (startIndex + offset) % sourceWords.length;
      batch.add(sourceWords[index]);
    }

    if (normalizedKey.isNotEmpty) {
      _ensurePracticeDate();
      _practiceStore.launchCursors[normalizedKey] =
          (startIndex + safeCursorAdvance) % sourceWords.length;
      _persistPracticeDashboard();
    }

    return batch.toList(growable: false);
  }

  PracticeReviewExportPayload _buildPracticeReviewExportPayloadImpl({
    Iterable<PracticeSessionRecord>? records,
    Iterable<WordEntry>? wrongNotebookEntries,
    Map<String, Object?> metadata = const <String, Object?>{},
  }) {
    final now = DateTime.now();
    final notebookEntries =
        (wrongNotebookEntries ?? practiceWrongNotebookEntries).toList(
          growable: false,
        );
    final sessions = (records ?? practiceSessionHistory).toList(
      growable: false,
    );
    final overallReasonCounts = <String, int>{};
    for (final session in sessions) {
      for (final entry in session.weakReasonCounts.entries) {
        overallReasonCounts.update(
          entry.key,
          (value) => value + entry.value,
          ifAbsent: () => entry.value,
        );
      }
    }
    return PracticeReviewExportPayload(
      exportedAt: now,
      summary: PracticeReviewExportSummary(
        todaySessions: _practiceStore.todaySessions,
        todayReviewed: _practiceStore.todayReviewed,
        todayRemembered: _practiceStore.todayRemembered,
        totalSessions: _practiceStore.totalSessions,
        totalReviewed: _practiceStore.totalReviewed,
        totalRemembered: _practiceStore.totalRemembered,
        todayAccuracy: practiceTodayAccuracy,
        totalAccuracy: practiceTotalAccuracy,
        lastSessionTitle: _practiceStore.lastSessionTitle,
        defaultQuestionType: _practiceStore.defaultQuestionType.storageValue,
      ),
      metadata: metadata,
      weakReasonCounts: overallReasonCounts,
      sessionHistory: sessions,
      wrongNotebook: notebookEntries
          .map(
            (entry) => PracticeExportWordEntry(
              id: entry.id,
              wordbookId: entry.wordbookId,
              word: entry.word,
              meaning: _practiceMeaningText(entry),
              reasons: practiceWeakReasonsForWord(entry),
              memoryProgress: memoryProgressForWordEntry(entry),
            ),
          )
          .toList(growable: false),
    );
  }

  Future<String?> _exportPracticeReviewDataImpl({
    required PracticeExportFormat format,
    String? directoryPath,
    String? fileName,
    Iterable<PracticeSessionRecord>? records,
    Iterable<WordEntry>? wrongNotebookEntries,
    Map<String, Object?> metadata = const <String, Object?>{},
  }) async {
    _setBusy(true, messageKey: 'processing');
    try {
      final contents = switch (format) {
        PracticeExportFormat.json => const JsonEncoder.withIndent('  ').convert(
          _buildPracticeReviewExportPayloadImpl(
            records: records,
            wrongNotebookEntries: wrongNotebookEntries,
            metadata: metadata,
          ).toJsonMap(),
        ),
        PracticeExportFormat.csv => _buildPracticeReviewCsv(records: records),
      };
      return await _practiceRepository.writeTextExport(
        contents: contents,
        defaultFileStem: 'xianyushengxi_practice_review',
        extension: format.extension,
        directoryPath: directoryPath,
        fileName: fileName,
      );
    } catch (error, stackTrace) {
      _log.e(
        'app_state',
        'export practice review failed',
        error: error,
        stackTrace: stackTrace,
      );
      _setMessage(
        'errorExportFailed',
        params: <String, Object?>{'error': error},
      );
      return null;
    } finally {
      _setBusy(false);
    }
  }

  PracticeWrongNotebookExportPayload
  _buildPracticeWrongNotebookExportPayloadImpl({
    required Iterable<WordEntry> entries,
    Map<String, Object?> metadata = const <String, Object?>{},
  }) {
    final resolvedEntries = _dedupePracticeEntries(entries);
    return PracticeWrongNotebookExportPayload(
      exportedAt: DateTime.now(),
      count: resolvedEntries.length,
      metadata: metadata,
      entries: resolvedEntries
          .map(
            (entry) => PracticeExportWordEntry(
              id: entry.id,
              wordbookId: entry.wordbookId,
              word: entry.word,
              meaning: _practiceMeaningText(entry),
              reasons: practiceWeakReasonsForWord(entry),
              memoryProgress: memoryProgressForWordEntry(entry),
            ),
          )
          .toList(growable: false),
    );
  }

  Future<String?> _exportPracticeWrongNotebookDataImpl({
    required Iterable<WordEntry> entries,
    required PracticeExportFormat format,
    String? directoryPath,
    String? fileName,
    Map<String, Object?> metadata = const <String, Object?>{},
  }) async {
    _setBusy(true, messageKey: 'processing');
    try {
      final resolvedEntries = _dedupePracticeEntries(entries);
      final contents = switch (format) {
        PracticeExportFormat.json => const JsonEncoder.withIndent('  ').convert(
          _buildPracticeWrongNotebookExportPayloadImpl(
            entries: resolvedEntries,
            metadata: metadata,
          ).toJsonMap(),
        ),
        PracticeExportFormat.csv => _buildPracticeWrongNotebookCsv(
          resolvedEntries,
        ),
      };
      return await _practiceRepository.writeTextExport(
        contents: contents,
        defaultFileStem: 'xianyushengxi_wrong_notebook',
        extension: format.extension,
        directoryPath: directoryPath,
        fileName: fileName,
      );
    } catch (error, stackTrace) {
      _log.e(
        'app_state',
        'export practice wrong notebook failed',
        error: error,
        stackTrace: stackTrace,
      );
      _setMessage(
        'errorExportFailed',
        params: <String, Object?>{'error': error},
      );
      return null;
    } finally {
      _setBusy(false);
    }
  }

  String _buildPracticeReviewCsv({Iterable<PracticeSessionRecord>? records}) {
    final sessions = (records ?? _practiceStore.sessionHistory).toList(
      growable: false,
    );
    final rows = <List<String>>[
      <String>[
        'title',
        'practiced_at',
        'total',
        'remembered',
        'accuracy_percent',
        'weak_reason_counts',
      ],
    ];
    for (final session in sessions) {
      final accuracy = session.total <= 0
          ? 0
          : ((session.remembered / session.total) * 100).round();
      rows.add(<String>[
        session.title,
        session.practicedAt.toIso8601String(),
        '${session.total}',
        '${session.remembered}',
        '$accuracy',
        session.weakReasonCounts.entries
            .map((entry) => '${entry.key}:${entry.value}')
            .join('|'),
      ]);
    }

    String escape(String value) {
      final normalized = value.replaceAll('"', '""');
      if (normalized.contains(',') ||
          normalized.contains('\n') ||
          normalized.contains('\r')) {
        return '"$normalized"';
      }
      return normalized;
    }

    return rows.map((row) => row.map(escape).join(',')).join('\n');
  }

  String _buildPracticeWrongNotebookCsv(Iterable<WordEntry> entries) {
    final rows = <List<String>>[
      <String>[
        'word',
        'meaning',
        'wordbook_id',
        'reasons',
        'times_played',
        'times_correct',
        'accuracy_percent',
        'next_review',
      ],
    ];
    for (final entry in entries) {
      final progress = memoryProgressForWordEntry(entry);
      final timesPlayed = progress?.timesPlayed ?? 0;
      final timesCorrect = progress?.timesCorrect ?? 0;
      final accuracy = timesPlayed <= 0
          ? 0
          : ((timesCorrect / timesPlayed) * 100).round();
      rows.add(<String>[
        entry.word,
        _practiceMeaningText(entry),
        '${entry.wordbookId}',
        practiceWeakReasonsForWord(entry).join('|'),
        '$timesPlayed',
        '$timesCorrect',
        '$accuracy',
        progress?.nextReview?.toIso8601String() ?? '',
      ]);
    }

    String escape(String value) {
      final normalized = value.replaceAll('"', '""');
      if (normalized.contains(',') ||
          normalized.contains('\n') ||
          normalized.contains('\r')) {
        return '"$normalized"';
      }
      return normalized;
    }

    return rows.map((row) => row.map(escape).join(',')).join('\n');
  }

  void _loadPracticeDashboard() {
    final data = _settings.loadPracticeDashboard();
    _practiceDashboardLoaded = true;
    _practiceStore.trackedEntriesByWord.clear();
    _practiceStore.dateKey = data.date.trim();
    _practiceStore.todaySessions = data.todaySessions;
    _practiceStore.todayReviewed = data.todayReviewed;
    _practiceStore.todayRemembered = data.todayRemembered;
    _practiceStore.totalSessions = data.totalSessions;
    _practiceStore.totalReviewed = data.totalReviewed;
    _practiceStore.totalRemembered = data.totalRemembered;
    _practiceStore.lastSessionTitle = data.lastSessionTitle.trim();
    final trackedEntries = data.trackedEntries
        .map((entry) => entry.toWordEntry())
        .toList(growable: false);
    final trackedEntriesByKey = <String, WordEntry>{
      for (var index = 0; index < trackedEntries.length; index += 1)
        if (data.trackedEntries[index].wordbookId > 0)
          _practiceTrackingKeyForEntry(trackedEntries[index]):
              trackedEntries[index],
    }..removeWhere((key, _) => key.isEmpty);
    _practiceStore.rememberedWords = _normalizePracticeTrackingKeys(
      data.rememberedWords,
      preferredEntries: trackedEntries,
    );
    _practiceStore.weakWords =
        _normalizePracticeTrackingKeys(
              data.weakWords,
              preferredEntries: trackedEntries,
            )
            .where((word) => !_practiceStore.rememberedWords.contains(word))
            .toList(growable: false);
    _practiceStore.weakWordReasons = _normalizePracticeWeakReasonMap(
      data.weakReasonIdsByWord,
      _practiceStore.weakWords,
      preferredEntries: trackedEntries,
    );
    _practiceStore.autoAddWeakWordsToTask =
        data.sessionPrefs.autoAddWeakWordsToTask;
    _practiceStore.autoPlayPronunciation =
        data.sessionPrefs.autoPlayPronunciation;
    _practiceStore.showHintsByDefault = data.sessionPrefs.showHintsByDefault;
    _practiceStore.showAnswerFeedbackDialog =
        data.sessionPrefs.showAnswerFeedbackDialog;
    _practiceStore.defaultQuestionType = data.sessionPrefs.defaultQuestionType;
    _practiceStore.roundSettings = data.roundSettings;
    _practiceStore.sessionHistory = data.history;
    _practiceStore.launchCursors = data.launchCursors;
    _practiceStore.trackedEntriesByWord
      ..clear()
      ..addEntries(trackedEntriesByKey.entries);
    _prunePracticeTrackedEntries();
    _prunePracticeWeakReasons();
  }

  void _ensurePracticeDate({bool persist = false}) {
    final today = _todayDateKey();
    if (_practiceStore.dateKey == today) return;
    _practiceStore.dateKey = today;
    _practiceStore.todaySessions = 0;
    _practiceStore.todayReviewed = 0;
    _practiceStore.todayRemembered = 0;
    if (persist) {
      _persistPracticeDashboard(immediate: true);
    }
  }

  String _todayDateKey() {
    final now = DateTime.now();
    final month = now.month.toString().padLeft(2, '0');
    final day = now.day.toString().padLeft(2, '0');
    return '${now.year}-$month-$day';
  }

  List<WordEntry> _practiceEntriesFromWords(List<String> trackedWords) {
    if (trackedWords.isEmpty) {
      return const <WordEntry>[];
    }
    final requested = trackedWords.map(_normalizeTrackedWord).toSet();
    final byTrackingKey = <String, WordEntry>{};
    final byLegacyWord = <String, WordEntry>{};
    // The recorded representative already wins for a full identity. Resolve it
    // before scanning; bare-word fallback must still keep scope-first order.
    for (final entry in _practiceStore.trackedEntriesByWord.values) {
      final key = _practiceTrackingKeyForEntry(entry);
      if (key.isNotEmpty && requested.contains(key)) byTrackingKey[key] = entry;
    }
    final unresolved = requested.difference(byTrackingKey.keys.toSet());

    void addEntries(Iterable<WordEntry> entries) {
      if (entries is IndexedWordEntries && _loadedWordbookId != null) {
        final indexed = entries;
        final ids = _wordbookRepository.findWordIdsByCollectionKeys(
          _loadedWordbookId!,
          indexed.orderedIds,
          unresolved,
          trackedHistory: true,
        );
        entries = ids.map((id) => indexed[indexed.indexForId(id)]);
      }
      for (final entry in entries) {
        final trackingKey = _practiceTrackingKeyForEntry(entry);
        if (trackingKey.isNotEmpty && unresolved.contains(trackingKey)) {
          byTrackingKey.putIfAbsent(trackingKey, () => entry);
        }
        final legacyKey = _normalizeTrackedWord(entry.word);
        if (legacyKey.isNotEmpty && unresolved.contains(legacyKey)) {
          byLegacyWord.putIfAbsent(legacyKey, () => entry);
        }
      }
    }

    if (unresolved.isNotEmpty) {
      final scope = _scopeWords;
      addEntries(scope);
      if (!identical(scope, _words)) addEntries(_words);
      addEntries(_practiceStore.trackedEntriesByWord.values);
    }
    if (byTrackingKey.isEmpty && byLegacyWord.isEmpty) {
      return const <WordEntry>[];
    }

    final output = <WordEntry>[];
    for (final word in trackedWords) {
      final normalized = _normalizeTrackedWord(word);
      final entry = byTrackingKey[normalized] ?? byLegacyWord[normalized];
      if (entry != null) {
        output.add(entry);
      }
    }
    return output;
  }

  List<WordEntry> _memoryStableEntries(List<WordEntry> words) {
    final tracked = MemoryLaneSelector.selectStableEntries(
      words: words,
      progressByWordId: _practiceStore.wordMemoryProgressByWordId,
    );
    final remembered = _practiceEntriesFromWords(
      _rememberedWords.toList(growable: false),
    );
    final practice = _practiceEntriesFromWords(_practiceStore.rememberedWords);
    return _mergeTrackedWordEntries(<List<WordEntry>>[
      tracked,
      remembered,
      practice,
    ]);
  }

  List<WordEntry> _practiceTaskEntriesForWords(List<WordEntry> words) {
    if (!identical(words, _words)) {
      return List<WordEntry>.unmodifiable(
        words.where(isTaskEntry).toList(growable: false),
      );
    }
    final taskIdentity = identityHashCode(_taskWords);
    if (_practiceCollectionWordsVersion == _wordsVersion &&
        _practiceCollectionTaskIdentity == taskIdentity &&
        _practiceTaskEntriesCache != null) {
      return _practiceTaskEntriesCache!;
    }
    _ensurePracticeCollectionCaches(taskIdentity: taskIdentity);
    return _practiceTaskEntriesCache!;
  }

  List<WordEntry> _practiceFavoriteEntriesForWords(List<WordEntry> words) {
    if (!identical(words, _words)) {
      return List<WordEntry>.unmodifiable(
        words.where(isFavoriteEntry).toList(growable: false),
      );
    }
    final favoriteIdentity = identityHashCode(_favorites);
    if (_practiceCollectionWordsVersion == _wordsVersion &&
        _practiceCollectionFavoriteIdentity == favoriteIdentity &&
        _practiceFavoriteEntriesCache != null) {
      return _practiceFavoriteEntriesCache!;
    }
    _ensurePracticeCollectionCaches(favoriteIdentity: favoriteIdentity);
    return _practiceFavoriteEntriesCache!;
  }

  void _ensurePracticeCollectionCaches({
    int? taskIdentity,
    int? favoriteIdentity,
  }) {
    final resolvedTaskIdentity = taskIdentity ?? identityHashCode(_taskWords);
    final resolvedFavoriteIdentity =
        favoriteIdentity ?? identityHashCode(_favorites);
    if (_practiceCollectionWordsVersion == _wordsVersion &&
        _practiceCollectionTaskIdentity == resolvedTaskIdentity &&
        _practiceCollectionFavoriteIdentity == resolvedFavoriteIdentity &&
        _practiceTaskEntriesCache != null &&
        _practiceFavoriteEntriesCache != null) {
      return;
    }
    final taskEntries = <WordEntry>[];
    final favoriteEntries = <WordEntry>[];
    Iterable<WordEntry> candidates = _words;
    final words = _words;
    final wordbookId = _loadedWordbookId;
    final keys = <String>{..._taskWords, ..._favorites};
    if (keys.isEmpty) {
      candidates = const [];
    } else if (words is IndexedWordEntries && wordbookId != null) {
      final ids = _wordbookRepository.findWordIdsByCollectionKeys(
        wordbookId,
        words.orderedIds,
        keys,
      );
      candidates = ids.map((id) => words[words.indexForId(id)]);
    }
    for (final entry in candidates) {
      if (isTaskEntry(entry)) {
        taskEntries.add(entry);
      }
      if (isFavoriteEntry(entry)) {
        favoriteEntries.add(entry);
      }
    }
    _practiceCollectionWordsVersion = _wordsVersion;
    _practiceCollectionTaskIdentity = resolvedTaskIdentity;
    _practiceCollectionFavoriteIdentity = resolvedFavoriteIdentity;
    _practiceTaskEntriesCache = List<WordEntry>.unmodifiable(taskEntries);
    _practiceFavoriteEntriesCache = List<WordEntry>.unmodifiable(
      favoriteEntries,
    );
  }

  void _ensurePracticeDerivedEntriesCache() {
    final memoryIdentity = identityHashCode(
      _practiceStore.wordMemoryProgressByWordId,
    );
    final memoryRevision = _practiceStore.wordMemoryProgressRevision;
    final rememberedIdentity = identityHashCode(_practiceStore.rememberedWords);
    final weakIdentity = identityHashCode(_practiceStore.weakWords);
    final legacyRememberedIdentity = identityHashCode(_rememberedWords);
    if (_practiceDerivedWordsVersion == _wordsVersion &&
        _practiceDerivedMemoryIdentity == memoryIdentity &&
        _practiceDerivedMemoryRevision == memoryRevision &&
        _practiceDerivedRememberedIdentity == rememberedIdentity &&
        _practiceDerivedWeakIdentity == weakIdentity &&
        _practiceDerivedLegacyRememberedIdentity == legacyRememberedIdentity &&
        _practiceRememberedEntriesCache != null &&
        _practiceWeakEntriesCache != null &&
        _practiceWrongNotebookEntriesCache != null) {
      return;
    }
    _practiceRememberedEntriesCache = List<WordEntry>.unmodifiable(
      _memoryStableEntries(_words),
    );
    _practiceWeakEntriesCache = List<WordEntry>.unmodifiable(
      _memoryRecoveryEntries(_words),
    );
    _practiceWrongNotebookEntriesCache = List<WordEntry>.unmodifiable(
      _practiceEntriesFromWords(_practiceStore.weakWords),
    );
    _practiceDerivedWordsVersion = _wordsVersion;
    _practiceDerivedMemoryIdentity = memoryIdentity;
    _practiceDerivedMemoryRevision = memoryRevision;
    _practiceDerivedRememberedIdentity = rememberedIdentity;
    _practiceDerivedWeakIdentity = weakIdentity;
    _practiceDerivedLegacyRememberedIdentity = legacyRememberedIdentity;
  }

  List<WordEntry> _memoryRecoveryEntries(List<WordEntry> words) {
    final tracked = MemoryLaneSelector.selectRecoveryEntries(
      words: words,
      progressByWordId: _practiceStore.wordMemoryProgressByWordId,
    );
    final practice = _practiceEntriesFromWords(_practiceStore.weakWords);
    final merged = _mergeTrackedWordEntries(<List<WordEntry>>[
      tracked,
      practice,
    ]);
    if (_rememberedWords.isEmpty) {
      return merged;
    }
    final rememberedKeys = _rememberedWords
        .map(_normalizeTrackedWord)
        .where((item) => item.isNotEmpty)
        .toSet();
    return merged
        .where(
          (entry) =>
              !rememberedKeys.contains(_practiceTrackingKeyForEntry(entry)),
        )
        .toList(growable: false);
  }

  void _refreshWordMemoryProgressCache(List<WordEntry> words) {
    final wordIds = <int>{
      ..._wordIdsFor(words),
      ..._practiceStore.trackedEntriesByWord.values
          .map((item) => item.id)
          .whereType<int>()
          .where((id) => id > 0),
    };
    if (wordIds.isEmpty) {
      _practiceStore.replaceWordMemoryProgress(
        const <int, WordMemoryProgress>{},
      );
      return;
    }

    final resolved = <int, WordMemoryProgress>{};
    final missing = <int>[];
    for (final wordId in wordIds) {
      final cached = _lookupMemoryProgressIndex(wordId);
      if (cached.found) {
        final progress = cached.value;
        if (progress != null) {
          resolved[wordId] = progress;
        }
      } else {
        missing.add(wordId);
      }
    }

    if (missing.isNotEmpty) {
      final fetched = _practiceRepository.getWordMemoryProgressByWordIds(
        missing,
      );
      for (final wordId in missing) {
        final progress = fetched[wordId];
        _rememberMemoryProgressIndex(wordId, progress);
        if (progress != null) {
          resolved[wordId] = progress;
        }
      }
    }
    _practiceStore.replaceWordMemoryProgress(resolved);
  }

  ({bool found, WordMemoryProgress? value}) _lookupMemoryProgressIndex(
    int wordId,
  ) {
    if (!_memoryProgressIndex.containsKey(wordId)) {
      return (found: false, value: null);
    }
    final value = _memoryProgressIndex.remove(wordId);
    _memoryProgressIndex[wordId] = value;
    return (found: true, value: value);
  }

  void _rememberMemoryProgressIndex(int wordId, WordMemoryProgress? progress) {
    if (wordId <= 0) {
      return;
    }
    _memoryProgressIndex.remove(wordId);
    _memoryProgressIndex[wordId] = progress;
    while (_memoryProgressIndex.length >
        AppState._maxMemoryProgressIndexEntries) {
      _memoryProgressIndex.remove(_memoryProgressIndex.keys.first);
    }
  }

  void _clearMemoryProgressIndex() {
    _memoryProgressIndex.clear();
    _practiceStore.replaceWordMemoryProgress(const <int, WordMemoryProgress>{});
  }

  List<WordEntry> _resolveTrackedPracticeEntries({
    required List<String> fallbackWords,
    List<WordEntry>? preferredEntries,
  }) {
    final sourceEntries =
        preferredEntries ?? _practiceEntriesFromWords(fallbackWords);
    if (sourceEntries.isEmpty) {
      return const <WordEntry>[];
    }
    final output = <WordEntry>[];
    final seen = <String>{};
    for (final entry in sourceEntries) {
      final identity = _wordEntryIdentity(entry);
      if (identity == null || !seen.add(identity)) {
        continue;
      }
      output.add(entry);
    }
    return output;
  }

  void _cachePracticeTrackedEntries({
    required List<WordEntry> rememberedEntries,
    required List<WordEntry> weakEntries,
  }) {
    if (rememberedEntries.isEmpty && weakEntries.isEmpty) {
      return;
    }

    for (final entry in <WordEntry>[...rememberedEntries, ...weakEntries]) {
      final key = _practiceTrackingKeyForEntry(entry);
      if (key.isEmpty) {
        continue;
      }
      _practiceStore.trackedEntriesByWord[key] = _buildPracticeTrackedEntryLite(
        entry,
      );
    }
    _prunePracticeTrackedEntries();
  }

  WordEntry _buildPracticeTrackedEntryLite(WordEntry entry) {
    final summaryMeaning = entry.summaryMeaningText.trim();
    final needsRawContentFallback =
        entry.entryUid?.trim().isNotEmpty != true &&
        (entry.primaryGloss?.trim().isNotEmpty != true &&
            summaryMeaning.isEmpty);
    return WordEntry(
      id: entry.id,
      wordbookId: entry.wordbookId,
      word: entry.word,
      entryUid: entry.entryUid,
      primaryGloss: entry.primaryGloss,
      meaning: summaryMeaning.isEmpty ? entry.meaning : summaryMeaning,
      rawContent: needsRawContentFallback ? entry.rawContent : '',
      fields: const <WordFieldItem>[],
    );
  }

  int _removePracticeWeakKeys(Set<String> keys) {
    if (keys.isEmpty || _practiceStore.weakWords.isEmpty) {
      return 0;
    }

    final nextWeakWords = _practiceStore.weakWords
        .where((word) => !keys.contains(_normalizeTrackedWord(word)))
        .toList(growable: false);
    final removed = _practiceStore.weakWords.length - nextWeakWords.length;
    if (removed <= 0) {
      return 0;
    }

    _practiceStore.weakWords = nextWeakWords;
    for (final key in keys) {
      _practiceStore.weakWordReasons.remove(key);
    }
    _prunePracticeTrackedEntries();
    _prunePracticeWeakReasons();
    _persistPracticeDashboard();
    _notifyPracticeChanged();
    return removed;
  }

  void _prunePracticeTrackedEntries() {
    final activeKeys = <String>{
      ..._practiceStore.rememberedWords.map(_normalizeTrackedWord),
      ..._practiceStore.weakWords.map(_normalizeTrackedWord),
    }.where((item) => item.isNotEmpty).toSet();
    _practiceStore.trackedEntriesByWord.removeWhere(
      (key, _) => !activeKeys.contains(key),
    );
  }

  void _prunePracticeWeakReasons() {
    final activeWeakKeys = _practiceStore.weakWords
        .map(_normalizeTrackedWord)
        .where((item) => item.isNotEmpty)
        .toSet();
    _practiceStore.weakWordReasons.removeWhere(
      (key, _) => !activeWeakKeys.contains(key),
    );
  }

  Map<String, List<String>> _normalizePracticeWeakReasonMap(
    Map<String, List<String>> raw,
    List<String> weakWords, {
    List<WordEntry>? preferredEntries,
  }) {
    if (weakWords.isEmpty) {
      return <String, List<String>>{};
    }
    final tokenToLegacyWord = <String, String>{
      for (final entry in preferredEntries ?? const <WordEntry>[])
        if (_practiceTrackingKeyForEntry(entry).isNotEmpty)
          _practiceTrackingKeyForEntry(entry): _normalizeTrackedWord(
            entry.word,
          ),
    };
    final output = <String, List<String>>{};
    for (final word in weakWords) {
      final key = _normalizeTrackedWord(word);
      final normalizedWord = tokenToLegacyWord[key] ?? key;
      if (key.isEmpty) {
        continue;
      }
      output[key] = _sanitizePracticeWeakReasons(
        raw[key] ?? raw[normalizedWord] ?? raw[word],
      );
    }
    return output;
  }

  List<String> _sanitizePracticeWeakReasons(Object? raw) {
    final normalized = <String>[];
    final items = raw is List ? raw : const <Object?>[];
    for (final item in items) {
      final value = '${item ?? ''}'.trim();
      if (!practiceWeakReasonIds.contains(value) ||
          normalized.contains(value)) {
        continue;
      }
      normalized.add(value);
    }
    if (normalized.isEmpty) {
      return const <String>['recall'];
    }
    return normalized;
  }

  void _updatePracticeWeakReasonMap({
    required List<String> rememberedWords,
    required List<String> weakWords,
    required Map<String, List<String>> weakReasonsByWord,
  }) {
    for (final word in rememberedWords) {
      final key = _normalizeTrackedWord(word);
      if (key.isNotEmpty) {
        _practiceStore.weakWordReasons.remove(key);
      }
    }
    for (final word in weakWords) {
      final key = _normalizeTrackedWord(word);
      if (key.isEmpty) {
        continue;
      }
      _practiceStore.weakWordReasons[key] = List<String>.from(
        weakReasonsByWord[key] ?? const <String>['recall'],
        growable: false,
      );
    }
    _prunePracticeWeakReasons();
  }

  void _appendPracticeSessionHistory({
    required String title,
    required int total,
    required int remembered,
    required Map<String, List<String>> weakReasonIdsByWord,
  }) {
    final reasonCounts = <String, int>{};
    for (final reasons in weakReasonIdsByWord.values) {
      for (final reason in reasons) {
        reasonCounts.update(reason, (value) => value + 1, ifAbsent: () => 1);
      }
    }
    final nextHistory = <PracticeSessionRecord>[
      PracticeSessionRecord(
        title: title.trim(),
        practicedAt: DateTime.now(),
        total: total,
        remembered: remembered,
        weakReasonCounts: reasonCounts,
      ),
      ..._practiceStore.sessionHistory,
    ];
    _practiceStore.sessionHistory = nextHistory
        .take(AppState._practiceSessionHistoryLimit)
        .toList(growable: false);
  }

  List<WordEntry> _dedupePracticeEntries(Iterable<WordEntry> entries) {
    final output = <WordEntry>[];
    final seen = <String>{};
    for (final entry in entries) {
      final key = _wordEntryIdentity(entry);
      if (key == null || !seen.add(key)) {
        continue;
      }
      output.add(entry);
    }
    return output;
  }

  String _practiceMeaningText(WordEntry entry) {
    return entry.displayMeaning.trim();
  }

  bool _isStablePracticeProgress(WordMemoryProgress? progress, DateTime now) {
    if (progress == null || !progress.isTracked) {
      return false;
    }
    if (progress.timesCorrect <= 0 || progress.consecutiveCorrect <= 0) {
      return false;
    }
    final nextReview = progress.nextReview;
    if (nextReview == null) {
      return false;
    }
    return nextReview.isAfter(now);
  }

  void _updateWordMemoryProgress({
    required List<WordEntry> rememberedEntries,
    required List<WordEntry> weakEntries,
    bool immediate = true,
  }) {
    if (rememberedEntries.isEmpty && weakEntries.isEmpty) {
      return;
    }

    final progressByWordId = _practiceStore.wordMemoryProgressByWordId;
    final updatedAt = DateTime.now();
    var changed = false;

    void persistProgress(WordEntry entry, {required bool remembered}) {
      final wordId = entry.id;
      if (wordId == null || wordId <= 0) {
        return;
      }
      final previous =
          progressByWordId[wordId] ?? WordMemoryProgress(wordId: wordId);
      final result = MemoryAlgorithm.sm2(
        quality: remembered ? 4 : 1,
        previousEaseFactor: previous.easeFactor,
        previousInterval: previous.intervalDays,
        consecutiveCorrect: previous.consecutiveCorrect,
      );
      final nextProgress = previous.copyWith(
        timesPlayed: previous.timesPlayed + 1,
        timesCorrect: previous.timesCorrect + (remembered ? 1 : 0),
        lastPlayed: updatedAt,
        familiarity: result.familiarity,
        easeFactor: result.easeFactor,
        intervalDays: result.intervalDays,
        nextReview: DateTime.tryParse(result.nextReview),
        consecutiveCorrect: result.consecutiveCorrect,
        memoryState: result.memoryState,
      );
      if (immediate) {
        _practiceRepository.upsertWordMemoryProgress(nextProgress);
      } else {
        _queuePracticeMemoryProgress(nextProgress);
      }
      progressByWordId[wordId] = nextProgress;
      _rememberMemoryProgressIndex(wordId, nextProgress);
      changed = true;
    }

    for (final entry in rememberedEntries) {
      persistProgress(entry, remembered: true);
    }
    for (final entry in weakEntries) {
      persistProgress(entry, remembered: false);
    }

    if (changed) {
      _practiceStore.markWordMemoryProgressChanged();
    }
  }

  String? _wordEntryIdentity(WordEntry entry) {
    final identity = entry.stableIdentityKey.trim();
    if (identity.isEmpty) {
      return null;
    }
    return identity;
  }

  List<String> _normalizePracticeWords(Object? value) {
    if (value is! List) {
      return const <String>[];
    }
    final normalized = <String>[];
    for (final item in value) {
      final word = '$item'.trim();
      if (word.isEmpty || normalized.contains(word)) {
        continue;
      }
      normalized.add(word);
    }
    return normalized.take(40).toList(growable: false);
  }

  List<String> _normalizePracticeTrackingKeys(
    Object? value, {
    List<WordEntry>? preferredEntries,
  }) {
    final words = _normalizePracticeWords(value);
    if (preferredEntries == null || preferredEntries.isEmpty) {
      return words;
    }
    final byLegacyWord = <String, String>{
      for (final entry in preferredEntries)
        if (_normalizeTrackedWord(entry.word).isNotEmpty)
          _normalizeTrackedWord(entry.word): _practiceTrackingKeyForEntry(
            entry,
          ),
    };
    final normalized = <String>[];
    for (final word in words) {
      final legacyKey = _normalizeTrackedWord(word);
      final resolved = byLegacyWord[legacyKey] ?? word.trim();
      if (resolved.isEmpty ||
          normalized.any((item) => _normalizeTrackedWord(item) == legacyKey)) {
        continue;
      }
      normalized.add(resolved);
    }
    return normalized.take(40).toList(growable: false);
  }

  List<String> _mergePracticeWords({
    required List<String> primary,
    required List<String> existing,
    Set<String> excluded = const <String>{},
  }) {
    final merged = <String>[];

    void addWord(String raw) {
      final value = raw.trim();
      if (value.isEmpty || excluded.contains(value) || merged.contains(value)) {
        return;
      }
      merged.add(value);
    }

    for (final item in primary) {
      addWord(item);
    }
    for (final item in existing) {
      addWord(item);
    }
    return merged.take(40).toList(growable: false);
  }

  void _updateRememberedWordsStatus({
    required List<String> rememberedWords,
    required List<String> weakWords,
  }) {
    if (rememberedWords.isEmpty && weakWords.isEmpty) {
      return;
    }
    final next = Set<String>.from(_rememberedWords);
    for (final word in weakWords) {
      next.remove(_normalizeTrackedWord(word));
    }
    for (final word in rememberedWords) {
      final normalized = _normalizeTrackedWord(word);
      if (normalized.isNotEmpty) {
        next.add(normalized);
      }
    }
    if (setEquals(next, _rememberedWords)) {
      return;
    }
    _rememberedWords = next;
    if (!_supportsAtomicPracticePersistence) {
      _settings.saveRememberedWords(_rememberedWords);
    }
  }

  List<WordEntry> _mergeTrackedWordEntries(List<List<WordEntry>> groups) {
    if (groups.isEmpty) {
      return const <WordEntry>[];
    }
    final merged = <WordEntry>[];
    final seen = <String>{};
    for (final group in groups) {
      for (final entry in group) {
        final identity = _wordEntryIdentity(entry);
        if (identity == null || !seen.add(identity)) {
          continue;
        }
        merged.add(entry);
      }
    }
    return merged;
  }

  String _normalizeTrackedWord(String value) {
    return value.trim().toLowerCase();
  }

  String _practiceTrackingKeyForEntry(WordEntry entry) {
    return _normalizeTrackedWord(entry.collectionReferenceKey);
  }

  List<String> _trackingKeysFromEntries(List<WordEntry> entries) {
    final normalized = <String>[];
    for (final entry in entries) {
      final key = _practiceTrackingKeyForEntry(entry);
      if (key.isEmpty || normalized.contains(key)) {
        continue;
      }
      normalized.add(key);
    }
    return normalized.take(40).toList(growable: false);
  }

  List<String> _practiceDisplayWords(List<String> trackedWords) {
    final resolvedEntries = _practiceEntriesFromWords(trackedWords);
    if (resolvedEntries.isNotEmpty) {
      return resolvedEntries.map((entry) => entry.word).toList(growable: false);
    }
    final output = <String>[];
    for (final tracked in trackedWords) {
      final text = tracked.trim();
      if (text.isEmpty) {
        continue;
      }
      final fallback = text.startsWith('word:') ? text.substring(5) : text;
      if (fallback.isEmpty || output.contains(fallback)) {
        continue;
      }
      output.add(fallback);
    }
    return output;
  }
}

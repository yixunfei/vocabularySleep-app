part of 'app_state.dart';

extension _AppStatePlayback on AppState {
  Future<Wordbook?> _ensureSelectedWordbookLoadedForPlayback() {
    final selected = _selectedWordbook;
    if (_disposed || selected == null || selectedWordbookLoaded) {
      return Future.value(selected);
    }
    final pending = _pendingSelectedWordbookLoad;
    if (pending != null &&
        pending.wordbookId == selected.id &&
        pending.generation == _wordbookLoadGeneration) {
      return pending.result;
    }
    final generation = ++_wordbookLoadGeneration;
    final completer = Completer<Wordbook?>();
    // Register before busy notifications: synchronous listeners may reenter.
    _pendingSelectedWordbookLoad = (
      wordbookId: selected.id,
      generation: generation,
      result: completer.future,
    );
    void release() {
      if (identical(_pendingSelectedWordbookLoad?.result, completer.future)) {
        _pendingSelectedWordbookLoad = null;
      }
    }

    unawaited(
      _runSelectedWordbookLoad(selected, generation).then<void>(
        (value) {
          release();
          completer.complete(value);
        },
        onError: (Object error, StackTrace stack) {
          release();
          completer.completeError(error, stack);
        },
      ),
    );
    return completer.future;
  }

  Future<Wordbook?> _runSelectedWordbookLoad(
    Wordbook selected,
    int loadGeneration,
  ) => LearningPerformanceTrace.async('wordbook.load', () async {
    final showBusy = !_busy || _wordbookLoadBusyGeneration != null;
    if (showBusy) {
      _wordbookLoadBusyGeneration = loadGeneration;
      _setBusy(
        true,
        messageKey: 'busyLoadingWordbook',
        params: <String, Object?>{'name': selected.name},
        detail: AppI18n(_uiLanguage).t('busyPatienceHint'),
      );
    }
    try {
      if (_disposed ||
          loadGeneration != _wordbookLoadGeneration ||
          _selectedWordbook?.id != selected.id) {
        return _selectedWordbook;
      }
      _selectedWordbook = selected;
      final nextWords = await _queryWordbookEntriesAsync(selected);
      if (_disposed ||
          loadGeneration != _wordbookLoadGeneration ||
          _selectedWordbook?.id != selected.id) {
        return _selectedWordbook;
      }
      _setWords(nextWords);
      final restoredIndex = _playbackProgressIndexForWordbook(selected);
      final restoredEntries = _searchQuery.trim().isEmpty
          ? _words
          : _scopeWords;
      if (restoredIndex >= 0 && restoredIndex < restoredEntries.length) {
        _setCurrentWordByEntry(restoredEntries[restoredIndex]);
      } else if (_currentWordIndex >= _words.length) {
        _currentWordIndex = _words.isEmpty ? 0 : (_words.length - 1);
      }
      _ensureCurrentWordInScope();
      resetTestModeProgress();
      _notifyStateChanged();
    } finally {
      if (_wordbookLoadBusyGeneration == loadGeneration) {
        _wordbookLoadBusyGeneration = null;
        if (!_disposed && loadGeneration == _wordbookLoadGeneration) {
          _setBusy(false);
        }
      }
    }
    return _selectedWordbook;
  });

  Future<void> _syncPlaybackToSelectedWordbook(Wordbook wordbook) async {
    if (!_playbackStore.isPlaying ||
        _playbackStore.isPaused ||
        _playbackStore.playingWordbookId == wordbook.id) {
      return;
    }

    final scopeWords = _scopeWords;
    if (scopeWords.isEmpty) {
      await stop();
      return;
    }

    final activeWord = currentWord;
    var startIndex = 0;
    if (activeWord != null) {
      final scopedIndex = _indexOfWordEntry(scopeWords, activeWord);
      if (scopedIndex >= 0) {
        startIndex = scopedIndex;
      }
    }
    final syncToken = ++_playbackStore.wordbookPlaybackSyncToken;
    final sessionId = ++_playbackStore.playSessionId;
    await _playback.stop();
    if (_disposed) return;
    if (syncToken != _playbackStore.wordbookPlaybackSyncToken ||
        sessionId != _playbackStore.playSessionId) {
      return;
    }
    if (_selectedWordbook?.id != wordbook.id) return;

    unawaited(
      _startPlaySession(
        scopeWords: scopeWords,
        startIndex: startIndex,
        playingWordbookId: wordbook.id,
        playingWordbookName: wordbook.name,
      ),
    );
  }

  Future<void> _preparePlayImpl() async {
    if (_disposed || _lexiconUpdateActive || lexiconMaintenanceActive) return;
    final selected = await _ensureSelectedWordbookLoadedForPlayback();
    if (_disposed || _lexiconUpdateActive || lexiconMaintenanceActive) return;
    final scopeWords = _scopeWords;
    if (selected == null || scopeWords.isEmpty || _playbackStore.isPlaying) {
      _log.w(
        'app_state',
        'prepare play ignored',
        data: <String, Object?>{
          'selectedWordbook': selected?.id,
          'scopeWords': scopeWords.length,
          'isPlaying': _playbackStore.isPlaying,
        },
      );
      return;
    }

    final activeWord = currentWord;
    var startIndex = 0;
    if (activeWord != null) {
      final scopedIndex = _indexOfWordEntry(scopeWords, activeWord);
      if (scopedIndex >= 0) startIndex = scopedIndex;
    }
    var words = scopeWords;
    final safeStart = startIndex.clamp(0, words.length - 1);
    final sessionId = ++_playbackStore.playSessionId;
    final loadGeneration = _wordbookLoadGeneration;
    var published = false;
    try {
      if (words is IndexedWordEntries) {
        words = await words.snapshot();
        if (_disposed ||
            sessionId != _playbackStore.playSessionId ||
            loadGeneration != _wordbookLoadGeneration) {
          return;
        }
      }
      if (_disposed) return;
      published = true;

      _playbackStore.isPlaying = false;
      _playbackStore.isPaused = true;
      _playbackStore.playingWordbookId = selected.id;
      _playbackStore.playingWordbookName = selected.name;
      _playbackStore.playingScopeWords = words;
      _playbackStore.playingScopeIndex = safeStart;
      _playbackStore.playingWord = words[safeStart].word;
      _rememberPlaybackProgressImpl(words[safeStart]);
      _playbackStore.resetUnitProgress();
      _notifyPlaybackChanged();

      await _playback.preparePlay(
        words: words,
        startIndex: safeStart,
        config: _config,
        resolveWord: (index, word) {
          return _hydrateWordEntryIfNeeded(word);
        },
        onWordChanged: (index, word) {
          if (sessionId != _playbackStore.playSessionId) return;
          final nextWord = word;
          if (index >= 0 && index < words.length) {
            _playbackStore.playingScopeIndex = index;
          } else {
            _playbackStore.playingScopeIndex = _indexOfWordEntry(
              words,
              nextWord,
            );
          }
          _playbackStore.playingWord = nextWord.word;
          _rememberPlaybackProgressImpl(nextWord);
          _playbackStore.resetUnitProgress();
          if (_selectedWordbook?.id == _playbackStore.playingWordbookId) {
            _setCurrentWordByEntry(nextWord);
            resetTestModeProgress();
          }
          _notifyPlaybackChanged();
        },
        onUnitChanged: (current, total, unit) {
          if (sessionId != _playbackStore.playSessionId) return;
          _playbackStore.setUnitProgress(current, total, unit);
        },
        onFinished: () {
          if (sessionId != _playbackStore.playSessionId) return;
          _flushPlaybackProgressPersist();
          _clearPlaybackSession(notify: true);
        },
      );
      _log.i('app_state', 'Playback prepared successfully');
    } catch (error, stackTrace) {
      if (_disposed ||
          sessionId != _playbackStore.playSessionId ||
          (!published && loadGeneration != _wordbookLoadGeneration)) {
        return;
      }
      _log.e(
        'app_state',
        'playback prepare failed',
        error: error,
        stackTrace: stackTrace,
        data: <String, Object?>{
          'wordbookId': _playbackStore.playingWordbookId,
          'scopeWords': words.length,
          'startIndex': safeStart,
        },
      );
      _setMessage(
        'errorInitFailed',
        params: <String, Object?>{'error': 'prepare playback: $error'},
      );
      _clearPlaybackSession(notify: true);
    }
  }

  Future<void> _startPreparedPlayImpl() async {
    if (_disposed || _lexiconUpdateActive || lexiconMaintenanceActive) return;
    if (_playbackStore.isPlaying || !_playback.isPrepared) {
      _log.w(
        'app_state',
        'start prepared play ignored',
        data: {
          'isPlaying': _playbackStore.isPlaying,
          'isPrepared': _playback.isPrepared,
        },
      );
      return;
    }
    _playbackStore.isPlaying = true;
    _playbackStore.isPaused = false;
    _notifyPlaybackChanged();
    try {
      await _playback.startPreparedPlay();
    } catch (error, stackTrace) {
      _log.e(
        'app_state',
        'start prepared play failed',
        error: error,
        stackTrace: stackTrace,
      );
      _setMessage(
        'errorInitFailed',
        params: <String, Object?>{'error': 'start playback: $error'},
      );
      _clearPlaybackSession(notify: true);
    }
  }

  Future<void> _playImpl() async {
    if (_disposed || _lexiconUpdateActive || lexiconMaintenanceActive) return;
    final selected = await _ensureSelectedWordbookLoadedForPlayback();
    final scopeWords = _scopeWords;
    if (selected == null || scopeWords.isEmpty || _playbackStore.isPlaying) {
      _log.w(
        'app_state',
        'play ignored',
        data: <String, Object?>{
          'selectedWordbook': selected?.id,
          'scopeWords': scopeWords.length,
          'isPlaying': _playbackStore.isPlaying,
        },
      );
      return;
    }

    final activeWord = currentWord;
    var startIndex = 0;
    if (activeWord != null) {
      final scopedIndex = _indexOfWordEntry(scopeWords, activeWord);
      if (scopedIndex >= 0) startIndex = scopedIndex;
    }
    await _startPlaySession(
      scopeWords: scopeWords,
      startIndex: startIndex,
      playingWordbookId: selected.id,
      playingWordbookName: selected.name,
    );
  }

  Future<void> _startPlaySession({
    required List<WordEntry> scopeWords,
    required int startIndex,
    required int playingWordbookId,
    required String playingWordbookName,
  }) async {
    if (_disposed || _lexiconUpdateActive || lexiconMaintenanceActive) return;
    if (scopeWords.isEmpty) return;
    var words = scopeWords;
    final safeStart = startIndex.clamp(0, words.length - 1);
    final sessionId = ++_playbackStore.playSessionId;
    final loadGeneration = _wordbookLoadGeneration;
    var published = false;
    try {
      if (words is IndexedWordEntries) {
        words = await words.snapshot();
        if (_disposed ||
            sessionId != _playbackStore.playSessionId ||
            loadGeneration != _wordbookLoadGeneration) {
          return;
        }
      }
      if (_disposed) return;
      published = true;

      _playbackStore.isPlaying = true;
      _playbackStore.isPaused = false;
      _playbackStore.playingWordbookId = playingWordbookId;
      _playbackStore.playingWordbookName = playingWordbookName;
      _playbackStore.playingScopeWords = words;
      _playbackStore.playingScopeIndex = safeStart;
      _playbackStore.playingWord = words[safeStart].word;
      _rememberPlaybackProgressImpl(words[safeStart]);
      _playbackStore.resetUnitProgress();
      _notifyPlaybackChanged();

      await _playback.playWords(
        words: words,
        startIndex: safeStart,
        config: _config,
        resolveWord: (index, word) {
          return _hydrateWordEntryIfNeeded(word);
        },
        onWordChanged: (index, word) {
          if (sessionId != _playbackStore.playSessionId) return;
          final nextWord = word;
          if (index >= 0 && index < words.length) {
            _playbackStore.playingScopeIndex = index;
          } else {
            _playbackStore.playingScopeIndex = _indexOfWordEntry(
              words,
              nextWord,
            );
          }
          _playbackStore.playingWord = nextWord.word;
          _rememberPlaybackProgressImpl(nextWord);
          _playbackStore.resetUnitProgress();
          if (_selectedWordbook?.id == _playbackStore.playingWordbookId) {
            _setCurrentWordByEntry(nextWord);
            resetTestModeProgress();
          }
          _notifyPlaybackChanged();
        },
        onUnitChanged: (current, total, unit) {
          if (sessionId != _playbackStore.playSessionId) return;
          _playbackStore.setUnitProgress(current, total, unit);
        },
        onFinished: () {
          if (sessionId != _playbackStore.playSessionId) return;
          _flushPlaybackProgressPersist();
          _clearPlaybackSession(notify: true);
        },
      );
    } catch (error, stackTrace) {
      if (_disposed ||
          sessionId != _playbackStore.playSessionId ||
          (!published && loadGeneration != _wordbookLoadGeneration)) {
        return;
      }
      _log.e(
        'app_state',
        'playback crashed',
        error: error,
        stackTrace: stackTrace,
        data: <String, Object?>{
          'wordbookId': _playbackStore.playingWordbookId,
          'scopeWords': words.length,
          'startIndex': safeStart,
        },
      );
      _setMessage(
        'errorInitFailed',
        params: <String, Object?>{'error': 'playback: $error'},
      );
      _clearPlaybackSession(notify: true);
    }
  }

  Future<void> _pauseOrResumeImpl() async {
    if (_disposed || _lexiconUpdateActive || lexiconMaintenanceActive) return;
    if (!_playbackStore.isPlaying) {
      _log.w('app_state', 'pauseOrResume ignored because not playing');
      return;
    }
    final session = _playbackStore.playSessionId;
    final pauseRevision = ++_playbackStore.pauseRevision;
    final wasPaused = isPaused;
    try {
      if (wasPaused) {
        await _playback.resume();
      } else {
        await _playback.pause();
      }
      if (_disposed ||
          !isPlaying ||
          session != _playbackStore.playSessionId ||
          pauseRevision != _playbackStore.pauseRevision) {
        return;
      }
      _playbackStore.isPaused = !wasPaused;
      if (!wasPaused) _flushPlaybackProgressPersist();
      _notifyPlaybackChanged();
    } catch (error, stackTrace) {
      _log.e(
        'app_state',
        'pauseOrResume failed',
        error: error,
        stackTrace: stackTrace,
      );
      _setMessage(
        'errorInitFailed',
        params: <String, Object?>{'error': 'pause/resume: $error'},
      );
      _notifyStateChanged();
    }
  }

  Future<bool> _replayStudySpeech(String text) async {
    bool available() =>
        !_disposed &&
        !busy &&
        !wordbookImportActive &&
        !lexiconMaintenanceActive;
    if (_studySpeechReplayActive || !available() || text.trim().isEmpty) {
      return false;
    }
    _studySpeechReplayActive = true;
    final session = _playbackStore.playSessionId;
    final shouldPause = isPlaying && !isPaused;
    final pauseRevision = _playbackStore.pauseRevision + (shouldPause ? 1 : 0);
    bool samePlayback() =>
        !_disposed &&
        session == _playbackStore.playSessionId &&
        pauseRevision == _playbackStore.pauseRevision;
    try {
      if (shouldPause) await _pauseOrResumeImpl();
      if (!available() || !samePlayback() || (isPlaying && !isPaused)) {
        return false;
      }
      final played = await _previewPronunciation(
        text,
        showMessage: false,
        isActive: () => samePlayback() && available(),
      );
      return played && samePlayback();
    } finally {
      try {
        if (shouldPause && samePlayback() && isPlaying && isPaused) {
          await _pauseOrResumeImpl();
        }
      } finally {
        _studySpeechReplayActive = false;
      }
    }
  }

  Future<void> _stopPlaybackImpl() async {
    _pronunciationPreviewGeneration += 1;
    try {
      _playbackStore.playSessionId += 1;
      await _playback.stop();
    } catch (error, stackTrace) {
      _log.e('app_state', 'stop failed', error: error, stackTrace: stackTrace);
    } finally {
      _flushPlaybackProgressPersist();
      _clearPlaybackSession(notify: true);
    }
  }

  Future<void> _skipCurrentWordImpl() => _playback.skipCurrentWord();

  Future<void> _playPreviousWordImpl() async {
    final scopeWords = _scopeWords;
    if (scopeWords.isEmpty) return;
    final current = currentWord;
    final currentScopeIndex = current == null
        ? 0
        : _indexOfWordEntry(scopeWords, current);
    final safeIndex = currentScopeIndex < 0 ? 0 : currentScopeIndex;
    final nextScopeIndex =
        (safeIndex - 1 + scopeWords.length) % scopeWords.length;
    _setCurrentWordByEntry(scopeWords[nextScopeIndex]);
    _rememberPlaybackProgressImpl(scopeWords[nextScopeIndex]);
    resetTestModeProgress();
    _notifyPlaybackChanged();
  }

  Future<void> _playNextWordImpl() async {
    final scopeWords = _scopeWords;
    if (scopeWords.isEmpty) return;
    final current = currentWord;
    final currentScopeIndex = current == null
        ? 0
        : _indexOfWordEntry(scopeWords, current);
    final safeIndex = currentScopeIndex < 0 ? 0 : currentScopeIndex;
    final nextScopeIndex = (safeIndex + 1) % scopeWords.length;
    _setCurrentWordByEntry(scopeWords[nextScopeIndex]);
    _rememberPlaybackProgressImpl(scopeWords[nextScopeIndex]);
    resetTestModeProgress();
    _notifyPlaybackChanged();
  }

  Future<void> _jumpToPlayingWordbookImpl() async {
    final playingId = _playbackStore.playingWordbookId;
    if (playingId == null) return;
    final target = _wordbooks
        .where((book) => book.id == playingId)
        .cast<Wordbook?>()
        .firstOrNull;
    if (target == null) return;
    final focusIndex = _playbackStore.playingScopeWords.isEmpty
        ? null
        : _playbackStore.playingScopeIndex.clamp(
            0,
            _playbackStore.playingScopeWords.length - 1,
          );
    final focusEntry = focusIndex == null
        ? null
        : _playbackStore.playingScopeWords[focusIndex];
    final focusWord = focusEntry?.word ?? _playbackStore.playingWord;
    await selectWordbook(
      target,
      focusWord: focusWord,
      focusWordId: focusEntry?.id,
    );
    final hasFocusedEntry = focusEntry != null
        ? _indexOfWordEntry(_scopeWords, focusEntry) >= 0
        : (focusWord != null
              ? _indexOfExactWordText(_scopeWords, focusWord) >= 0
              : true);
    if (_searchQuery.trim().isNotEmpty && !hasFocusedEntry) {
      _searchQuery = '';
      _wordbookSearchStore.cancel();
      _currentWordCacheValid = false;
      await selectWordbook(
        target,
        focusWord: focusWord,
        focusWordId: focusEntry?.id,
      );
    }
  }

  Future<void> _playCurrentWordbookImpl() async {
    if (_selectedWordbook == null) return;
    if (!selectedWordbookLoaded) {
      final loaded = await _loadSelectedWordbookImpl();
      if (!loaded) return;
    }
    if (_playbackStore.isPlaying) {
      await stop();
    }
    await play();
  }

  Future<bool> _loadSelectedWordbookImpl() async {
    final selected = _selectedWordbook;
    if (selected == null) {
      return false;
    }
    await _ensureSelectedWordbookLoadedForPlayback();
    return selectedWordbookLoaded;
  }

  Future<void> _movePlaybackPreviousWordImpl() async {
    if (!_playbackStore.isPlaying || _playbackStore.playingScopeWords.isEmpty) {
      return;
    }
    final current = _playbackStore.playingScopeIndex.clamp(
      0,
      _playbackStore.playingScopeWords.length - 1,
    );
    final target =
        (current - 1 + _playbackStore.playingScopeWords.length) %
        _playbackStore.playingScopeWords.length;
    await _restartPlaybackFromPlayingScope(target);
  }

  Future<void> _movePlaybackNextWordImpl() async {
    if (!_playbackStore.isPlaying || _playbackStore.playingScopeWords.isEmpty) {
      return;
    }
    final current = _playbackStore.playingScopeIndex.clamp(
      0,
      _playbackStore.playingScopeWords.length - 1,
    );
    final target = (current + 1) % _playbackStore.playingScopeWords.length;
    await _restartPlaybackFromPlayingScope(target);
  }

  Future<void> _movePlaybackToWordImpl(WordEntry entry) async {
    if (!_playbackStore.isPlaying || _playbackStore.playingScopeWords.isEmpty) {
      return;
    }
    final target = _indexOfWordEntry(_playbackStore.playingScopeWords, entry);
    if (target < 0) {
      return;
    }
    await _restartPlaybackFromPlayingScope(target);
  }

  Future<void> _restartPlaybackFromPlayingScope(int targetIndex) async {
    if (_disposed) return;
    _playbackStore.queuedPlaybackScopeTarget = targetIndex;
    if (_playbackStore.playbackScopeRestarting) {
      return;
    }
    _playbackStore.playbackScopeRestarting = true;
    try {
      while (_playbackStore.queuedPlaybackScopeTarget != null) {
        if (_disposed) break;
        final pending = _playbackStore.queuedPlaybackScopeTarget!;
        _playbackStore.queuedPlaybackScopeTarget = null;
        await _restartPlaybackFromPlayingScopeInternal(pending);
        if (_disposed) break;
        if (!_playbackStore.isPlaying) break;
      }
    } finally {
      _playbackStore.playbackScopeRestarting = false;
    }
  }

  Future<void> _restartPlaybackFromPlayingScopeInternal(int targetIndex) async {
    if (_disposed) return;
    final playingId = _playbackStore.playingWordbookId;
    final playingName = _playbackStore.playingWordbookName;
    if (playingId == null ||
        playingName == null ||
        _playbackStore.playingScopeWords.isEmpty) {
      return;
    }
    final words = _playbackStore.playingScopeWords;
    final safeTarget = targetIndex.clamp(0, words.length - 1);
    _playbackStore.playingScopeIndex = safeTarget;
    _playbackStore.playingWord = words[safeTarget].word;
    _rememberPlaybackProgressImpl(words[safeTarget]);
    if (_selectedWordbook?.id == playingId) {
      _setCurrentWordByEntry(words[safeTarget]);
      resetTestModeProgress();
      _notifyPlaybackChanged();
    }
    _playbackStore.playSessionId += 1;
    final restartSessionId = _playbackStore.playSessionId;
    await _playback.stop();
    if (_disposed || restartSessionId != _playbackStore.playSessionId) {
      return;
    }
    if (_playbackStore.playingWordbookId != playingId) {
      return;
    }
    unawaited(
      _startPlaySession(
        scopeWords: words,
        startIndex: safeTarget,
        playingWordbookId: playingId,
        playingWordbookName: playingName,
      ),
    );
  }

  void _clearPlaybackSession({required bool notify}) {
    _playbackStore.isPlaying = false;
    _playbackStore.isPaused = false;
    _playbackStore.resetUnitProgress();
    _playbackStore.playingWordbookId = null;
    _playbackStore.playingWordbookName = null;
    _playbackStore.playingWord = null;
    _playbackStore.playingScopeWords = <WordEntry>[];
    _playbackStore.playingScopeIndex = 0;
    _playbackStore.queuedPlaybackScopeTarget = null;
    _playbackStore.playbackScopeRestarting = false;
    if (notify) {
      _notifyPlaybackChanged();
    }
  }
}

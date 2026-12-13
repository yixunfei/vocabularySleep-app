part of 'app_state.dart';

extension _AppStateWordDetails on AppState {
  Future<void> _primeCurrentWordDetails() {
    if (_wordbookRepository is! RevisionedWordDetails || _disposed) {
      return Future<void>.value();
    }
    _wordDetailsPrimeRequested = true;
    return _wordDetailsPrimeRunner ??= _drainCurrentWordDetails().whenComplete(
      () {
        _wordDetailsPrimeRunner = null;
        if (_wordDetailsPrimeRequested && !_disposed) {
          unawaited(_primeCurrentWordDetails());
        }
      },
    );
  }

  Future<void> _drainCurrentWordDetails() async {
    while (_wordDetailsPrimeRequested && !_disposed) {
      _wordDetailsPrimeRequested = false;
      final selection = _wordSelectionGeneration;
      final book = _wordbookLoadGeneration;
      try {
        final entry = currentWord;
        if (entry == null) continue;
        await _hydrateWordEntryIfNeeded(entry);
        if (!_disposed &&
            selection == _wordSelectionGeneration &&
            book == _wordbookLoadGeneration) {
          _notifyStateChanged();
        }
      } catch (error, stack) {
        if (_disposed ||
            selection != _wordSelectionGeneration ||
            book != _wordbookLoadGeneration) {
          continue;
        }
        _log.e(
          'word_details',
          'Selected word detail load failed',
          error: error,
          stackTrace: stack,
        );
        _setMessage('wordbook.details.load_failed');
        _notifyStateChanged();
      }
    }
  }

  FutureOr<WordEntry> _hydrateWordEntryIfNeeded(WordEntry entry) {
    if (_disposed) throw StateError('AppState disposed');
    final repository = _wordbookRepository;
    final revision = repository is RevisionedWordDetails
        ? (repository as RevisionedWordDetails).wordDetailsRevision(entry)
        : null;
    final wordbook = _resolveWordbookForEntry(entry);
    if (revision == null &&
        (wordbook == null || !_shouldUseLiteWordQueries(wordbook))) {
      return entry;
    }
    final key = _hydrationCacheKey(entry);
    final cached = _hydratedWordCache[key];
    if (cached != null) {
      _touchHydratedWordCache(key, cached);
      return cached;
    }
    final pending = _pendingWordDetails[key];
    if (pending != null) return pending;
    if (_pendingWordDetails.length >= 8) {
      throw StateError('Word detail queue full');
    }
    final generation = _wordDetailsGeneration;
    WordEntry complete(WordEntry? hydrated) {
      if (_disposed ||
          generation != _wordDetailsGeneration ||
          key != _hydrationCacheKey(entry)) {
        throw StateError('Word details invalidated while loading');
      }
      if (hydrated == null) {
        if (revision != null) {
          throw StateError('Canonical word details missing');
        }
        return entry;
      }
      _touchHydratedWordCache(key, hydrated);
      return hydrated;
    }

    final loaded = repository.hydrateWordEntry(entry);
    if (loaded is! Future<WordEntry?>) return complete(loaded);
    late final Future<WordEntry> operation;
    operation = loaded.then(complete).whenComplete(() {
      if (identical(_pendingWordDetails[key], operation)) {
        _pendingWordDetails.remove(key);
      }
    });
    _pendingWordDetails[key] = operation;
    return operation;
  }

  String _hydrationCacheKey(WordEntry entry) {
    final repository = _wordbookRepository;
    final revision = repository is RevisionedWordDetails
        ? (repository as RevisionedWordDetails).wordDetailsRevision(entry)
        : null;
    if (revision != null) return 'detail:$revision';
    final id = entry.id;
    if (id != null && id > 0) return 'wb:${entry.wordbookId}|id:$id';
    final entryUid = entry.entryUid?.trim() ?? '';
    if (entryUid.isNotEmpty) return 'wb:${entry.wordbookId}|uid:$entryUid';
    return 'wb:${entry.wordbookId}|word:${entry.word}|gloss:${entry.primaryGloss ?? ''}';
  }

  void _touchHydratedWordCache(String key, WordEntry entry) {
    _hydratedWordCache.remove(key);
    _hydratedWordCache[key] = entry;
    while (_hydratedWordCache.length > AppState._maxHydratedWordCacheEntries) {
      _hydratedWordCache.remove(_hydratedWordCache.keys.first);
    }
    _currentWordCacheValid = false;
  }

  void _clearHydratedWordCache() {
    _wordDetailsGeneration++;
    _pendingWordDetails.clear();
    _hydratedWordCache.clear();
    _currentWordCacheValid = false;
  }
}

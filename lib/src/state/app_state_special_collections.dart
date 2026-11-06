part of 'app_state.dart';

extension _AppStateSpecialCollections on AppState {
  Future<void> _syncSpecialWordbooks() {
    if (_disposed) return Future.value();
    _specialCollectionRequest++;
    return _specialCollectionSync ??= _restoreSpecialCollections().whenComplete(
      () => _specialCollectionSync = null,
    );
  }

  Future<void> _restoreSpecialCollections() async {
    while (!_disposed) {
      while (_practiceSubmissionBarrier != null) {
        await _practiceSubmissionBarrier!.future;
        if (_disposed) return;
      }
      final request = _specialCollectionRequest;
      final books = _wordbooks;
      final favorites = _favorites, tasks = _taskWords;
      final favoriteKeys = LearningPerformanceTrace.sync(
        'collections.capture_favorites',
        () => Set<String>.of(favorites),
      );
      final taskKeys = LearningPerformanceTrace.sync(
        'collections.capture_tasks',
        () => Set<String>.of(tasks),
      );
      final repository = _wordbookRepository;
      final native = repository is DatabaseWordbookRepository
          ? repository
          : null;
      final version = native?.specialCollectionReadVersion;
      bool isCurrent() =>
          !_disposed &&
          request == _specialCollectionRequest &&
          _practiceSubmissionBarrier == null &&
          identical(books, _wordbooks) &&
          identical(favorites, _favorites) &&
          identical(tasks, _taskWords) &&
          setEquals(favoriteKeys, _favorites) &&
          setEquals(taskKeys, _taskWords) &&
          version == native?.specialCollectionReadVersion;
      final favoriteId = books
          .where((book) => book.path == 'builtin:favorites')
          .firstOrNull
          ?.id;
      final taskId = books
          .where((book) => book.path == 'builtin:task')
          .firstOrNull
          ?.id;
      SpecialCollectionKeys result;
      try {
        result =
            native != null &&
                !kIsWeb &&
                native.databasePath != ':memory:' &&
                native.databasePath.isNotEmpty
            ? await native.readSpecialCollectionKeys(
                favoriteBookId: favoriteId,
                taskBookId: taskId,
              )
            : SpecialCollectionKeys(
                favorites: await _readSpecialKeysPaged(favoriteId),
                tasks: await _readSpecialKeysPaged(taskId),
              );
      } catch (_) {
        if (!isCurrent()) continue;
        rethrow;
      }
      if (!isCurrent()) continue;
      // Public getters expose mutable Sets. Prepare both before publishing.
      final nextFavorites = LearningPerformanceTrace.sync(
        'collections.copy_favorites',
        () => Set<String>.of(result.favorites),
      );
      final nextTasks = LearningPerformanceTrace.sync(
        'collections.copy_tasks',
        () => Set<String>.of(result.tasks),
      );
      if (favoriteId != null) {
        LearningPerformanceTrace.sync('collections.persist_favorites', () {
          final prepared = result.favoriteSetting;
          if (prepared == null) {
            _persistSpecialWordSet('favorites', nextFavorites);
          } else {
            _settings.savePreparedStringSet('favorites', prepared);
          }
        });
      }
      if (taskId != null) {
        LearningPerformanceTrace.sync('collections.persist_tasks', () {
          final prepared = result.taskSetting;
          if (prepared == null) {
            _persistSpecialWordSet('taskWords', nextTasks);
          } else {
            _settings.savePreparedStringSet('taskWords', prepared);
          }
        });
      }
      _favorites = nextFavorites;
      _taskWords = nextTasks;
      LearningPerformanceTrace.sync('collections.notify', _notifyStateChanged);
      if (request == _specialCollectionRequest) return;
    }
  }

  Future<Set<String>> _readSpecialKeysPaged(int? bookId) async {
    final keys = <String>{};
    if (bookId == null) return keys;
    for (var offset = 0; !_disposed; offset += 100) {
      final page = _wordbookRepository.getWords(
        bookId,
        limit: 100,
        offset: offset,
      );
      keys.addAll(page.map((entry) => entry.collectionReferenceKey));
      if (page.length < 100) return keys;
      await Future<void>.delayed(Duration.zero);
    }
    return keys;
  }
}

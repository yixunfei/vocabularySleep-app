part of 'app_state.dart';

extension _AppStateCollections on AppState {
  // Special-book membership is complete, not a UI page. Keep only identity
  // strings between full-entry batches (raw-only identity needs full content).
  Set<String> _readSpecialCollectionKeys(int wordbookId) {
    const pageSize = 100;
    final keys = <String>{};
    for (var offset = 0; ; offset += pageSize) {
      final page = _wordbookRepository.getWords(
        wordbookId,
        limit: pageSize,
        offset: offset,
      );
      keys.addAll(page.map((entry) => entry.collectionReferenceKey));
      if (page.length < pageSize) return keys;
    }
  }

  bool get _collectionsReady =>
      !_disposed &&
      selectedWordbook != null &&
      selectedWordbookLoaded &&
      _loadedWordbookId == selectedWordbook!.id &&
      !busy &&
      !wordbookImportActive &&
      _practiceSubmissionBarrier == null;

  Future<PracticeCollectionEntries?> _preparePracticeCollections() async {
    if (!_collectionsReady) return null;
    final bookId = _loadedWordbookId!;
    final scope = _words;
    final version = _wordsVersion, generation = _wordbookLoadGeneration;
    final tasks = _taskWords, favorites = _favorites;
    final taskKeys = Set<String>.of(tasks);
    final favoriteKeys = Set<String>.of(favorites);
    bool isCurrent() =>
        _collectionsReady &&
        _loadedWordbookId == bookId &&
        identical(_words, scope) &&
        _wordsVersion == version &&
        _wordbookLoadGeneration == generation &&
        identical(_taskWords, tasks) &&
        identical(_favorites, favorites) &&
        setEquals(_taskWords, taskKeys) &&
        setEquals(_favorites, favoriteKeys);

    PracticeCollectionEntries result(
      List<WordEntry> taskWords,
      List<WordEntry> favoriteWords,
    ) => PracticeCollectionEntries(
      wordbookId: bookId,
      taskWords: taskWords,
      favoriteWords: favoriteWords,
      isCurrent: isCurrent,
    );
    final repository = _wordbookRepository;
    final path = repository.databasePath;
    if (!kIsWeb &&
        scope is IndexedWordEntries &&
        repository is DatabaseWordbookRepository &&
        path.isNotEmpty &&
        path != ':memory:') {
      final ids = await preparePracticeCollections(
        PracticeCollectionRequest(
          databasePath: path,
          wordbookId: bookId,
          orderedIds: scope.orderedIds,
          taskKeys: taskKeys,
          favoriteKeys: favoriteKeys,
        ),
        isCurrent: isCurrent,
      );
      if (ids == null || !isCurrent()) return null;
      List<WordEntry> view(List<int> ids) {
        return IndexedWordEntries(
          orderedIds: ids,
          initialEntries: const [],
          loadIds: (page) => repository.getWordsLiteByIds(bookId, page),
          loadHeadwords: (page) =>
              repository.getWordHeadwordsByIds(bookId, page),
          snapshotLoader: () => loadPracticeCollectionSnapshot(
            databasePath: path,
            wordbookId: bookId,
            orderedIds: ids,
          ),
        );
      }

      return PracticeCollectionEntries(
        wordbookId: bookId,
        taskWords: view(ids.taskIds),
        favoriteWords: view(ids.favoriteIds),
        isCurrent: isCurrent,
        loadFullIds: (selectedIds) => loadPracticeCollectionSnapshot(
          databasePath: path,
          wordbookId: bookId,
          orderedIds: selectedIds,
        ),
      );
    }
    // Loaded full entries can have raw-content identity absent from lite rows.
    // Match their actual objects, preserving the existing small-scope semantics.
    try {
      final indices = await runPracticeCollectionsFromMemory(
        scope: scope,
        taskKeys: taskKeys,
        favoriteKeys: favoriteKeys,
      );
      if (!isCurrent()) return null;
      return result(
        List<WordEntry>.unmodifiable(indices.tasks.map((i) => scope[i])),
        List<WordEntry>.unmodifiable(indices.favorites.map((i) => scope[i])),
      );
    } catch (_) {
      if (!isCurrent()) return null;
      rethrow;
    }
  }
}

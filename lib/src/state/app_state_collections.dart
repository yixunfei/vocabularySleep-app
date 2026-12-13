part of 'app_state.dart';

extension _AppStateCollections on AppState {
  bool get _collectionsSourceReady =>
      !_disposed &&
      selectedWordbook != null &&
      selectedWordbookLoaded &&
      _loadedWordbookId == selectedWordbook!.id &&
      !busy &&
      !wordbookImportActive;

  bool get _collectionsReady =>
      _collectionsSourceReady && _practiceSubmissionBarrier == null;

  Future<PracticeCollectionEntries?> _preparePracticeCollections() async {
    if (!_collectionsReady) return null;
    final bookId = _loadedWordbookId!;
    final scope = _words;
    final version = _wordsVersion, generation = _wordbookLoadGeneration;
    final tasks = _taskWords, favorites = _favorites;
    final taskKeys = Set<String>.of(tasks);
    final favoriteKeys = Set<String>.of(favorites);
    bool isSourceCurrent() =>
        _collectionsSourceReady &&
        _loadedWordbookId == bookId &&
        identical(_words, scope) &&
        _wordsVersion == version &&
        _wordbookLoadGeneration == generation &&
        identical(_taskWords, tasks) &&
        identical(_favorites, favorites) &&
        setEquals(_taskWords, taskKeys) &&
        setEquals(_favorites, favoriteKeys);
    bool isCurrent() => _practiceSubmissionBarrier == null && isSourceCurrent();

    PracticeCollectionEntries result(
      List<WordEntry> taskWords,
      List<WordEntry> favoriteWords,
    ) => PracticeCollectionEntries(
      wordbookId: bookId,
      taskWords: taskWords,
      favoriteWords: favoriteWords,
      isCurrent: isCurrent,
      isSourceCurrent: isSourceCurrent,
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
        isSourceCurrent: isSourceCurrent,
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

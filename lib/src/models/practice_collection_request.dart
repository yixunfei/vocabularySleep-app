/// An immutable native read request, independent of UI scope loaders.
class PracticeCollectionRequest {
  PracticeCollectionRequest({
    required this.databasePath,
    required this.wordbookId,
    required List<int> orderedIds,
    required Set<String> taskKeys,
    required Set<String> favoriteKeys,
  }) : orderedIds = List.unmodifiable(orderedIds),
       taskKeys = Set.unmodifiable(taskKeys),
       favoriteKeys = Set.unmodifiable(favoriteKeys);

  final String databasePath;
  final int wordbookId;
  final List<int> orderedIds;
  final Set<String> taskKeys;
  final Set<String> favoriteKeys;
}

/// Ordered membership only: callers retain their original word scope.
class PracticeCollectionIds {
  PracticeCollectionIds({
    required List<int> taskIds,
    required List<int> favoriteIds,
  }) : taskIds = List.unmodifiable(taskIds),
       favoriteIds = List.unmodifiable(favoriteIds);

  final List<int> taskIds;
  final List<int> favoriteIds;
}

import 'package:flutter/foundation.dart';
import '../../models/word_entry.dart';

typedef PracticeCollectionIndices = ({List<int> tasks, List<int> favorites});
typedef _Input = ({
  List<WordEntry> scope,
  Set<String> tasks,
  Set<String> favorites,
});

/// Explicit memory/custom-repository path, never a failed-file-read fallback.
Future<PracticeCollectionIndices> runPracticeCollectionsFromMemory({
  required List<WordEntry> scope,
  required Set<String> taskKeys,
  required Set<String> favoriteKeys,
}) => compute(_match, (
  scope: List<WordEntry>.unmodifiable(scope),
  tasks: Set<String>.unmodifiable(taskKeys),
  favorites: Set<String>.unmodifiable(favoriteKeys),
));

PracticeCollectionIndices _match(_Input input) {
  final tasks = <int>[], favorites = <int>[];
  for (var index = 0; index < input.scope.length; index++) {
    final key = input.scope[index].collectionReferenceKey;
    if (input.tasks.contains(key)) tasks.add(index);
    if (input.favorites.contains(key)) favorites.add(index);
  }
  return (tasks: tasks, favorites: favorites);
}

import 'word_entry.dart';

/// A UI-isolate view. Check validity before displaying or launching a session.
/// Indexed lists keep their full snapshot loader; do not eagerly copy them.
class PracticeCollectionEntries {
  const PracticeCollectionEntries({
    required this.wordbookId,
    required this.taskWords,
    required this.favoriteWords,
    required this.isCurrent,
    this.loadFullIds,
  });

  final int wordbookId;
  final List<WordEntry> taskWords;
  final List<WordEntry> favoriteWords;
  final bool Function() isCurrent;

  /// Native Indexed selections need full content before entering a session.
  final Future<List<WordEntry>> Function(List<int>)? loadFullIds;
}

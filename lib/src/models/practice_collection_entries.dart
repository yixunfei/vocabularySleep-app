import 'word_entry.dart';

/// A UI-isolate view. Check validity before displaying or launching a session.
/// Indexed lists keep their full snapshot loader; do not eagerly copy them.
class PracticeCollectionEntries {
  const PracticeCollectionEntries({
    required this.wordbookId,
    required this.taskWords,
    required this.favoriteWords,
    required bool Function() isCurrent,
    bool Function()? isSourceCurrent,
    this.loadFullIds,
  }) : isCurrent = isCurrent,
       isSourceCurrent = isSourceCurrent ?? isCurrent;

  final int wordbookId;
  final List<WordEntry> taskWords;
  final List<WordEntry> favoriteWords;
  final bool Function() isCurrent;

  /// Membership/version validity, including while this launch owns the writer.
  /// Does not grant permission to start another concurrent operation.
  final bool Function() isSourceCurrent;

  /// Legacy native sessions need full content; canonical sessions capture IDs.
  final Future<List<WordEntry>> Function(List<int>)? loadFullIds;
}

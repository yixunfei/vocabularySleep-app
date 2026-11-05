/// Stable boundary in a single wordbook's (sort_index, id) order.
class WordbookPageCursor {
  const WordbookPageCursor({
    required this.wordbookId,
    required this.sortIndex,
    required this.wordId,
    required this.before,
  });

  final int wordbookId;
  final int sortIndex;
  final int wordId;
  final bool before;
}

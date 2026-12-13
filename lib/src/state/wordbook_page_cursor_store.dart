import '../models/word_entry.dart';
import '../models/wordbook_page_cursor.dart';

/// Scalar boundaries only; invalidated with the corresponding deferred pages.
class WordbookPageCursorStore {
  static const maxBoundaries = 64;
  final _boundaries = <(int, bool), WordbookPageCursor>{};
  ({int wordbookId, int wordId, int offset})? _anchor;

  int get length => _boundaries.length;

  void clear() {
    _boundaries.clear();
    _anchor = null;
  }

  void recordAnchor(int wordbookId, int wordId, int offset) {
    _anchor = wordId > 0 && offset >= 0
        ? (wordbookId: wordbookId, wordId: wordId, offset: offset)
        : null;
  }

  ({int wordId, int beforeCount})? findAnchor(
    int wordbookId,
    int offset,
    int limit,
  ) {
    final anchor = _anchor;
    if (anchor == null ||
        anchor.wordbookId != wordbookId ||
        limit <= 0 ||
        anchor.offset < offset ||
        anchor.offset - offset >= limit) {
      return null;
    }
    return (wordId: anchor.wordId, beforeCount: anchor.offset - offset);
  }

  WordbookPageCursor? find(int wordbookId, int offset, int limit) {
    for (final key in [(offset, false), (offset + limit, true)]) {
      final cursor = _boundaries.remove(key);
      if (cursor == null) continue;
      if (cursor.wordbookId != wordbookId) continue;
      _boundaries[key] = cursor;
      return cursor;
    }
    return null;
  }

  void record(int offset, List<WordEntry> entries, {int? scopeWordbookId}) {
    if (entries.isEmpty) return;
    void add(int position, WordEntry entry, bool before) {
      final id = entry.id;
      final sortIndex = entry.sortIndex;
      if (id == null || id <= 0 || sortIndex == null) return;
      final key = (position, before);
      _boundaries.remove(key);
      _boundaries[key] = WordbookPageCursor(
        wordbookId: scopeWordbookId ?? entry.wordbookId,
        sortIndex: sortIndex,
        wordId: id,
        before: before,
      );
      while (_boundaries.length > maxBoundaries) {
        _boundaries.remove(_boundaries.keys.first);
      }
    }

    add(offset, entries.first, true);
    add(offset + entries.length, entries.last, false);
  }
}

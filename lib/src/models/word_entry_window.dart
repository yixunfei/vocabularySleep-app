import 'dart:collection';
import 'dart:math';

import 'word_entry.dart';

/// An indexed view of one immutable word-entry query generation. Its logical
/// length does not allocate entries; only accessed pages are retained.
class WordEntryWindow extends ListBase<WordEntry> {
  WordEntryWindow({
    required int length,
    required this.loadPage,
    List<WordEntry> initialEntries = const [],
  }) : _length = RangeError.checkNotNegative(length, 'length') {
    for (
      var offset = 0;
      offset < length && _pages.length < maxPages;
      offset += pageSize
    ) {
      final end = min(offset + pageSize, length);
      if (end > initialEntries.length) break;
      _pages[offset] = List<WordEntry>.unmodifiable(
        initialEntries.sublist(offset, end),
      );
    }
  }

  static const pageSize = 60;
  static const maxPages = 4;
  final int _length;
  final List<WordEntry> Function({required int limit, required int offset})
  loadPage;
  final _pages = <int, List<WordEntry>>{};

  int get retainedWordCount =>
      _pages.values.fold(0, (count, page) => count + page.length);

  @override
  int get length => _length;

  @override
  set length(int value) =>
      throw UnsupportedError('Read-only word-entry window');

  @override
  WordEntry operator [](int index) {
    RangeError.checkValidIndex(index, this);
    final offset = index ~/ pageSize * pageSize;
    var page = _pages.remove(offset);
    if (page == null) {
      final limit = min(pageSize, length - offset);
      page = List<WordEntry>.unmodifiable(
        loadPage(limit: limit, offset: offset),
      );
      if (page.length != limit) {
        throw StateError('Library query changed without window invalidation');
      }
    }
    _pages[offset] = page;
    while (_pages.length > maxPages) {
      _pages.remove(_pages.keys.first);
    }
    return page[index - offset];
  }

  @override
  void operator []=(int index, WordEntry value) =>
      throw UnsupportedError('Read-only word-entry window');
}

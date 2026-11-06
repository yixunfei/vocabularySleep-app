import 'dart:collection';
import 'dart:math';
import 'package:flutter/foundation.dart';

import 'word_entry.dart';
import 'word_entry_window_diagnostics.dart';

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
      if (_diagnosticsEnabled) _seededPages++;
    }
  }

  static const pageSize = 60;
  static const maxPages = 4;
  final int _length;
  final List<WordEntry> Function({required int limit, required int offset})
  loadPage;
  final _pages = <int, List<WordEntry>>{};
  static const _diagnosticsEnabled =
      !kReleaseMode && bool.fromEnvironment('LEARNING_PERFORMANCE_TRACE');
  int _hits = 0;
  int _misses = 0;
  int _loads = 0;
  int _failures = 0;
  int _evictions = 0;
  int _seededPages = 0;

  /// Pull a snapshot when diagnosing; no per-row events or retained history.
  /// A new query/window starts independent counters. Disabled in release.
  WordEntryWindowDiagnostics? get diagnostics => !_diagnosticsEnabled
      ? null
      : WordEntryWindowDiagnostics(
          hits: _hits,
          misses: _misses,
          loads: _loads,
          failures: _failures,
          evictions: _evictions,
          seededPages: _seededPages,
          retainedPages: _pages.length,
          retainedWords: retainedWordCount,
        );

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
      if (_diagnosticsEnabled) _misses++;
      final limit = min(pageSize, length - offset);
      try {
        page = List<WordEntry>.unmodifiable(
          loadPage(limit: limit, offset: offset),
        );
        if (page.length != limit) {
          throw StateError('Library query changed without window invalidation');
        }
      } catch (_) {
        if (_diagnosticsEnabled) _failures++;
        rethrow;
      }
      if (_diagnosticsEnabled) _loads++;
    } else {
      if (_diagnosticsEnabled) _hits++;
    }
    _pages[offset] = page;
    while (_pages.length > maxPages) {
      _pages.remove(_pages.keys.first);
      if (_diagnosticsEnabled) _evictions++;
    }
    return page[index - offset];
  }

  @override
  void operator []=(int index, WordEntry value) =>
      throw UnsupportedError('Read-only word-entry window');
}

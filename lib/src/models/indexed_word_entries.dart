import 'word_entry.dart';
import 'word_entry_window.dart';

/// Ordered word membership is complete; decoded entries remain paged.
class IndexedWordEntries extends WordEntryWindow {
  factory IndexedWordEntries({
    required List<int> orderedIds,
    required List<WordEntry> initialEntries,
    required List<WordEntry> Function(List<int> ids) loadIds,
    Future<List<WordEntry>> Function()? snapshotLoader,
    List<String> Function(List<int> ids)? loadHeadwords,
  }) {
    final ids = List<int>.unmodifiable(orderedIds);
    final initial = List<WordEntry>.unmodifiable(initialEntries);
    return IndexedWordEntries._(
      ids,
      initial,
      loadIds,
      snapshotLoader,
      loadHeadwords,
    );
  }

  IndexedWordEntries._(
    this.orderedIds,
    List<WordEntry> initial,
    List<WordEntry> Function(List<int> ids) loadIds,
    this._snapshotLoader,
    this._loadHeadwords,
  ) : super(
        length: orderedIds.length,
        initialEntries: initial,
        loadPage: ({required limit, required offset}) {
          return loadIds(orderedIds.sublist(offset, offset + limit));
        },
      );

  final List<int> orderedIds;
  final Future<List<WordEntry>> Function()? _snapshotLoader;

  final List<String> Function(List<int> ids)? _loadHeadwords;

  /// Scalar projection for sorting; does not populate or expand the row cache.
  List<String> headwordsAt(List<int> indices) {
    if (indices.isEmpty) return const [];
    final loader = _loadHeadwords;
    if (loader == null) return [for (final index in indices) this[index].word];
    final words = loader([for (final index in indices) orderedIds[index]]);
    if (words.length != indices.length) {
      throw StateError('Incomplete headword projection');
    }
    return words;
  }

  /// Sessions outlive edits to their source. Native sources supply a worker
  /// transaction; in-memory views can copy their existing entries directly.
  Future<List<WordEntry>> snapshot() async {
    final load = _snapshotLoader;
    final entries = load == null ? toList(growable: false) : await load();
    if (entries.length != orderedIds.length) {
      throw StateError('Incomplete word scope snapshot');
    }
    for (var index = 0; index < entries.length; index++) {
      if (entries[index].id != orderedIds[index]) {
        throw StateError('Word scope snapshot order changed');
      }
    }
    return List<WordEntry>.unmodifiable(entries);
  }

  late final Map<int, int> _positions = {
    for (var index = 0; index < orderedIds.length; index++)
      orderedIds[index]: index,
  };

  int indexForId(int id) => _positions[id] ?? -1;
}

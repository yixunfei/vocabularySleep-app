import 'word_entry.dart';
import 'word_entry_window.dart';

/// Ordered search membership is complete; decoded entries remain paged.
class SearchWordEntries extends WordEntryWindow {
  factory SearchWordEntries({
    required List<int> orderedIds,
    required List<WordEntry> initialEntries,
    required List<WordEntry> Function(List<int> ids) loadIds,
  }) {
    final ids = List<int>.unmodifiable(orderedIds);
    final initial = List<WordEntry>.unmodifiable(initialEntries);
    return SearchWordEntries._(ids, initial, loadIds);
  }

  SearchWordEntries._(
    this.orderedIds,
    List<WordEntry> initial,
    List<WordEntry> Function(List<int> ids) loadIds,
  ) : super(
        length: orderedIds.length,
        initialEntries: initial,
        loadPage: ({required limit, required offset}) {
          return loadIds(orderedIds.sublist(offset, offset + limit));
        },
      );

  final List<int> orderedIds;
  late final Map<int, int> _positions = {
    for (var index = 0; index < orderedIds.length; index++)
      orderedIds[index]: index,
  };

  int indexForId(int id) => _positions[id] ?? -1;
}

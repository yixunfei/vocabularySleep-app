import 'lexicon_entry_v2.dart';
import 'lexicon_overlay_v2.dart';
import 'word_entry.dart';

/// Full editable content and explicit overlay state, independent of UI labels.
class LexiconEditDraftV2 {
  LexiconEditDraftV2({
    required this.summary,
    required this.upstream,
    required this.current,
    required this.overlayVersion,
    required List<LexiconOverlayOp> operations,
    required List<LexiconOverlayConflict> conflicts,
  }) : operations = List.unmodifiable(operations),
       conflicts = List.unmodifiable(conflicts);
  final WordEntry summary;
  final LexiconEntryV2 upstream;
  final LexiconEntryV2 current;
  final int overlayVersion;
  final List<LexiconOverlayOp> operations;
  final List<LexiconOverlayConflict> conflicts;

  /// Resolve all choices before editing. Overlapping conflicts must agree;
  /// otherwise an ancestor choice could silently undo a descendant choice.
  LexiconEntryV2 resolveConflicts(List<bool> useSource) {
    if (useSource.length != conflicts.length) {
      throw const FormatException('Incomplete conflict choices');
    }
    final selected = [
      for (var i = 0; i < conflicts.length; i++)
        useSource[i] ? conflicts[i].upstream : conflicts[i].user,
    ];
    final resolved = LexiconOverlayV2.resolve(
      base: current,
      upstream: current,
      operations: [
        for (var i = 0; i < conflicts.length; i++)
          if (useSource[i])
            if (selected[i].exists)
              LexiconOverlayOp.set(conflicts[i].path, selected[i].value)
            else
              LexiconOverlayOp.clear(conflicts[i].path),
      ],
    ).entry;
    for (var i = 0; i < conflicts.length; i++) {
      Object? value = resolved.data;
      var exists = true;
      for (final key in conflicts[i].path) {
        if (value is! Map || !value.containsKey(key)) {
          exists = false;
          value = null;
          break;
        }
        value = value[key];
      }
      if (!LexiconValueSlot(exists, value).sameAs(selected[i])) {
        throw const FormatException(
          'Conflicting ancestor and descendant choices',
        );
      }
    }
    return resolved;
  }
}

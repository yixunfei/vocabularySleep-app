import 'lexicon_entry_v2.dart';
import 'lexicon_overlay_v2.dart';

/// Conservatively captures current legacy content, not historical edit intent.
class LexiconLegacyConversionV2 {
  LexiconLegacyConversionV2({
    required this.current,
    required List<LexiconOverlayOp> operations,
    required this.legacySha256,
    required this.contentSha256,
    required this.preservedRows,
    required this.mediaReferences,
  }) : operations = List.unmodifiable(operations);
  final LexiconEntryV2 current;
  final List<LexiconOverlayOp> operations;
  final String legacySha256;

  /// Effective content hash; current.revision still identifies the source base.
  final String contentSha256;
  final int preservedRows;
  final int mediaReferences;
}

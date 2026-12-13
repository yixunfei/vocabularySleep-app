import '../models/lexicon_book_update_v2.dart';
import '../models/lexicon_book_update_preview_v2.dart';

/// Explicit capability for installed canonical books, never legacy imports.
abstract interface class LexiconUpdateRepository {
  int? canonicalBookGeneration(int wordbookId);

  Future<LexiconBookUpdatePreviewV2> previewCanonicalBookUpdate(
    String source, {
    required int wordbookId,
  });

  Future<LexiconBookUpdateV2> updateCanonicalBook(
    String source, {
    required int wordbookId,
    required int expectedGeneration,
    required String requestId,
    String? expectedPackageId,
  });
}

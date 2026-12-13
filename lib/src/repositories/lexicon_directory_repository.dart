import '../models/lexicon_book_update_preview_v2.dart';
import '../services/lexicon_local_directory_v2.dart';

abstract interface class LexiconDirectoryRepository {
  LexiconLocalDirectoryV2? get offlineDirectory;
  Set<String> get installedDirectoryBookIds;
  Map<String, LexiconDirectoryInstallationV2> get installedDirectoryBooks;
  Future<void> installDirectoryBook(String bookId);
  Future<LexiconBookUpdatePreviewV2> previewDirectoryBookUpdate(
    String bookId, {
    required int wordbookId,
  });
}

import '../models/lexicon_wordbook_export_v2.dart';

abstract interface class LexiconExportRepository {
  bool canExportCanonicalBook(int wordbookId);
  Future<LexiconWordbookExportV2> exportCanonicalBook(
    int wordbookId,
    String outputRoot,
  );
}

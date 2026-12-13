import '../models/lexicon_collection_import_v2.dart';

abstract interface class LexiconCollectionImportRepository {
  bool canImportCollection(int wordbookId);

  Future<LexiconCollectionImportV2> importCollection(
    int wordbookId,
    String directory, {
    LexiconCollectionImportV2? confirmedPreview,
  });
}

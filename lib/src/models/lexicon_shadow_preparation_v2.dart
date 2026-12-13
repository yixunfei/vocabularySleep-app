/// A verified local preparation, not a migrated or switchable application.
class LexiconShadowPreparationV2 {
  const LexiconShadowPreparationV2({
    required this.directory,
    required this.sourcePath,
    required this.sourceFingerprint,
    required this.tableCount,
    required this.wordCount,
  });
  final String directory;
  final String sourcePath;
  final String sourceFingerprint;
  final int tableCount;
  final int wordCount;
}

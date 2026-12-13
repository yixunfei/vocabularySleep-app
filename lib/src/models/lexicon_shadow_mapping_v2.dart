/// Explicit old-book assignment. Package bytes must match this reviewed SHA.
class LexiconShadowBookSelectionV2 {
  const LexiconShadowBookSelectionV2({
    required this.oldBookId,
    required this.directory,
    required this.packageId,
  });
  final int oldBookId;
  final String directory;
  final String packageId;
}

/// Identity evidence only: content/overlay disposition is still pending.
class LexiconShadowMappingV2 {
  const LexiconShadowMappingV2({
    required this.directory,
    required this.wordCount,
    required this.boundCount,
    required this.quarantineCount,
  });
  final String directory;
  final int wordCount;
  final int boundCount;
  final int quarantineCount;
}

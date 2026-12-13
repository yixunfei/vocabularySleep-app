/// A content exchange artifact, not an application/user-data backup.
class LexiconWordbookExportV2 {
  const LexiconWordbookExportV2({
    required this.directory,
    required this.itemCount,
    required this.payloadBytes,
    required this.payloadSha256,
  });
  final String directory;
  final int itemCount;
  final int payloadBytes;
  final String payloadSha256;
}

/// Copied legacy members cannot be silently omitted from a canonical export.
class LexiconCollectionReconciliationRequired implements Exception {
  const LexiconCollectionReconciliationRequired();
  @override
  String toString() =>
      'Collection contains legacy copies without canonical identities';
}

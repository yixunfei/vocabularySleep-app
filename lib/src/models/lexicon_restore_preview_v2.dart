/// A verified new application copy, frozen for a later restart selection.
class LexiconRestorePreviewV2 {
  const LexiconRestorePreviewV2({
    required this.directory,
    required this.databaseSha256,
    required this.expectedGeneration,
    required this.books,
    required this.words,
    required this.packages,
    this.readings = 0,
    this.currentReadingDigest,
  });
  final String directory;
  final String databaseSha256;
  final int expectedGeneration;
  final int books;
  final int words;
  final int packages;
  final int readings;
  final String? currentReadingDigest;
}

class LexiconRuntimeLocationV2 {
  const LexiconRuntimeLocationV2({
    required this.databasePath,
    required this.contentRoot,
    required this.generation,
    this.isRollbackRehearsal = false,
    this.isLegacyRehearsal = false,
  });
  final String databasePath;
  final String contentRoot;
  final int generation;
  final bool isRollbackRehearsal;
  final bool isLegacyRehearsal;
}

/// A sealed candidate reviewed against one exact isolated source generation.
sealed class LexiconRehearsalPreviewV2 {
  const LexiconRehearsalPreviewV2({
    required this.directory,
    required this.expectedGeneration,
    required this.sourceSha256,
    required this.databaseSha256,
    required this.manifestSha256,
  });

  final String directory;
  final int expectedGeneration;
  final String sourceSha256;
  final String databaseSha256;
  final String manifestSha256;
}

class LexiconRollbackRehearsalPreviewV2 extends LexiconRehearsalPreviewV2 {
  const LexiconRollbackRehearsalPreviewV2({
    required super.directory,
    required super.expectedGeneration,
    required super.sourceSha256,
    required super.databaseSha256,
    required super.manifestSha256,
  });
}

class LexiconForwardRehearsalPreviewV2 extends LexiconRehearsalPreviewV2 {
  const LexiconForwardRehearsalPreviewV2({
    required super.directory,
    required super.expectedGeneration,
    required super.sourceSha256,
    required super.databaseSha256,
    required super.manifestSha256,
  });
}

/// A verified, inactive package and counts from one application read snapshot.
/// Conflict counts are estimates; commit resolves the latest user overlays.
class LexiconBookUpdatePreviewV2 {
  const LexiconBookUpdatePreviewV2({
    required this.wordbookId,
    required this.packageId,
    required this.directory,
    required this.expectedGeneration,
    required this.added,
    required this.reused,
    required this.retired,
    required this.reactivated,
    required this.changed,
    required this.conflicts,
  });

  final int wordbookId;
  final String packageId;
  final String directory;
  final int expectedGeneration;
  final int added;

  /// Includes reactivated items.
  final int reused;
  final int retired;
  final int reactivated;

  /// Reused items whose canonical revision differs, including reactivated ones.
  final int changed;
  final int conflicts;
  int get itemCount => added + reused;
}

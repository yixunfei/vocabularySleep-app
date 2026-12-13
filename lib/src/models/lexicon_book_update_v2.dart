/// Counts describe the committed update, including when its receipt is replayed.
class LexiconBookUpdateV2 {
  const LexiconBookUpdateV2({
    required this.wordbookId,
    required this.packageId,
    required this.generation,
    required this.added,
    required this.reused,
    required this.retired,
    required this.reactivated,
    required this.conflicts,
    this.alreadyApplied = false,
  });
  final int wordbookId;
  final String packageId;
  final int generation;
  final int added;
  final int reused;
  final int retired;
  final int reactivated;

  /// Number of current study items with at least one unresolved overlay conflict.
  final int conflicts;
  final bool alreadyApplied;
}

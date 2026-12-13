/// Immutable expectation captured when selecting a batch. The stored cursor
/// is compared before committing; startIndex may differ for fromStart/anchor.
class PinnedPracticeLaunchCursor {
  const PinnedPracticeLaunchCursor({
    required this.expectedCursor,
    required this.startIndex,
  });
  final int expectedCursor;
  final int startIndex;

  Map<String, int> toJson() => {
    'expectedCursor': expectedCursor,
    'startIndex': startIndex,
  };
}

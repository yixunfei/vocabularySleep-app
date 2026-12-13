/// Returns the indices of visible characters involved in an edit, including
/// both characters of an adjacent transposition.
(Set<int>, Set<int>) spellingDifferences(
  List<String> actual,
  List<String> expected,
) {
  final lengths = List.generate(
    actual.length + 1,
    (_) => List.filled(expected.length + 1, 0),
  );
  for (var i = 0; i <= actual.length; i++) {
    lengths[i][0] = i;
  }
  for (var j = 0; j <= expected.length; j++) {
    lengths[0][j] = j;
  }
  bool swaps(int i, int j) =>
      i >= 2 &&
      j >= 2 &&
      actual[i - 1] == expected[j - 2] &&
      actual[i - 2] == expected[j - 1];
  for (var i = 1; i <= actual.length; i++) {
    for (var j = 1; j <= expected.length; j++) {
      final same = actual[i - 1] == expected[j - 1];
      final choices = [
        lengths[i - 1][j - 1] + (same ? 0 : 1),
        lengths[i - 1][j] + 1,
        lengths[i][j - 1] + 1,
        if (swaps(i, j)) lengths[i - 2][j - 2] + 1,
      ];
      lengths[i][j] = choices.reduce((a, b) => a < b ? a : b);
    }
  }
  final actualEdits = <int>{}, expectedEdits = <int>{};
  var i = actual.length, j = expected.length;
  while (i > 0 || j > 0) {
    final cost = lengths[i][j];
    if (i > 0 && j > 0 && actual[i - 1] == expected[j - 1]) {
      i--;
      j--;
    } else if (swaps(i, j) && lengths[i - 2][j - 2] + 1 == cost) {
      actualEdits.addAll([--i, --i]);
      expectedEdits.addAll([--j, --j]);
    } else if (i > 0 && j > 0 && lengths[i - 1][j - 1] + 1 == cost) {
      actualEdits.add(--i);
      expectedEdits.add(--j);
    } else if (i > 0 && lengths[i - 1][j] + 1 == cost) {
      actualEdits.add(--i);
    } else {
      expectedEdits.add(--j);
    }
  }
  return (actualEdits, expectedEdits);
}

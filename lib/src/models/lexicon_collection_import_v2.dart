final class LexiconCollectionImportV2 {
  const LexiconCollectionImportV2({
    required this.manifestSha256,
    required this.items,
    required this.added,
  });

  final String manifestSha256;
  final int items;
  final int added;
  int get existing => items - added;
}

enum LexiconCollectionImportProblem {
  invalid,
  wrongCollection,
  changed,
  package,
  member,
}

final class LexiconCollectionImportException implements Exception {
  const LexiconCollectionImportException(this.problem, [this.identity]);
  final LexiconCollectionImportProblem problem;
  final String? identity;
  @override
  String toString() => 'Collection import ${problem.name}: $identity';
}

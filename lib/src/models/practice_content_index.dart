// Preserve letters, digits and combining marks; spelling accents are significant.
String normalizePracticeText(String value) => value.toLowerCase().replaceAll(
  RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true),
  '',
);

/// Synchronous lookup for immutable, normalized and ordered meaning candidates.
abstract interface class PracticeMeaningPool {
  int get length;
  int? indexOf(String normalized);
  String at(int index);
}

/// Derived queue content, safe to transfer independently of rich word objects.
/// It is never persisted; the first display text wins normalized duplicates.
final class PracticeContentIndex implements PracticeMeaningPool {
  factory PracticeContentIndex(Iterable<String> meanings) {
    final texts = <String>[];
    final indexes = <String, int>{};
    for (final meaning in meanings) {
      final text = meaning.trim();
      final normalized = normalizePracticeText(text);
      if (normalized.isNotEmpty && !indexes.containsKey(normalized)) {
        indexes[normalized] = texts.length;
        texts.add(text);
      }
    }
    return PracticeContentIndex._(
      List.unmodifiable(texts),
      Map.unmodifiable(indexes),
    );
  }

  const PracticeContentIndex._(this.meanings, this.meaningIndexes);
  final List<String> meanings;
  final Map<String, int> meaningIndexes;
  @override
  int get length => meanings.length;
  @override
  int? indexOf(String normalized) => meaningIndexes[normalized];
  @override
  String at(int index) => meanings[index];
}

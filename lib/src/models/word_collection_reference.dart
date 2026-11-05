import 'word_field.dart';

String? entryUidCollectionReference(String? entryUid) {
  final uid = sanitizeDisplayText(entryUid ?? '');
  return uid.isEmpty ? null : 'entry:$uid';
}

String wordCollectionReference({
  required String word,
  required String gloss,
  required String rawContent,
}) {
  final glossPart = sanitizeDisplayText(gloss);
  if (glossPart.isNotEmpty) {
    return 'word:${sanitizeDisplayText(word)}|gloss:$glossPart';
  }
  final rawPart = sanitizeDisplayText(rawContent);
  if (rawPart.isNotEmpty) {
    return 'word:${sanitizeDisplayText(word)}|raw:$rawPart';
  }
  return 'word:${sanitizeDisplayText(word)}';
}

/// Conservative prefix checks only; final membership always uses the full key.
/// Sorted keys avoid parsing ambiguous separators inside words or glosses.
class CollectionReferenceMatcher {
  CollectionReferenceMatcher(Set<String> keys, {this.trackedHistory = false})
    : _keys = Set.unmodifiable(keys),
      _wordKeys = keys.where((key) => key.startsWith('word:')).toList()..sort();

  // Historical callers supply trim/lowercase keys; exact collections do not.
  final bool trackedHistory;
  final Set<String> _keys;
  final List<String> _wordKeys;
  bool contains(String key) =>
      _keys.contains(trackedHistory ? key.trim().toLowerCase() : key);

  bool matchesLegacyWord(String decodedWord) =>
      trackedHistory && _keys.contains(decodedWord.trim().toLowerCase());

  bool mayMatchDecodedWord(String word) {
    final identityWord = sanitizeDisplayText(word);
    final base =
        'word:${trackedHistory ? identityWord.toLowerCase() : identityWord}';
    return contains(base) ||
        _hasPrefix('$base|gloss:') ||
        _hasPrefix('$base|raw:');
  }

  bool _hasPrefix(String prefix) {
    var low = 0;
    var high = _wordKeys.length;
    while (low < high) {
      final middle = low + ((high - low) ~/ 2);
      if (_wordKeys[middle].compareTo(prefix) < 0) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low < _wordKeys.length && _wordKeys[low].startsWith(prefix);
  }
}

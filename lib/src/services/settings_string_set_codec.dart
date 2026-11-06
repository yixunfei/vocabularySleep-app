import 'dart:convert';
import 'dart:typed_data';

/// The persisted StringSet contract: trim, drop empty, deduplicate, then sort.
List<String> normalizeStringSet(Set<String> values) =>
    values
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toSet()
        .toList(growable: false)
      ..sort();

/// Valid JSON UTF-8 produced only by the shared StringSet serializer.
/// A read-only view avoids copying the large payload again on publication.
final class PreparedStringSet {
  PreparedStringSet.fromValues(Set<String> values)
    : utf8Bytes = utf8
          .encode(jsonEncode(normalizeStringSet(values)))
          .asUnmodifiableView();

  final Uint8List utf8Bytes;
}

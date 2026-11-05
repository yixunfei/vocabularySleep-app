import 'word_field.dart';

/// Exact already-decoded values only; never normalize while comparing storage.
bool equivalentWordFields(List<WordFieldItem> left, List<WordFieldItem> right) {
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    final a = left[i], b = right[i];
    if (a.key != b.key ||
        a.label != b.label ||
        !_sameValue(a.value, b.value) ||
        a.style.backgroundHex != b.style.backgroundHex ||
        a.style.borderHex != b.style.borderHex ||
        a.style.textHex != b.style.textHex ||
        a.style.accentHex != b.style.accentHex ||
        !_sameStrings(a.tags, b.tags) ||
        a.media.length != b.media.length) {
      return false;
    }
    for (var j = 0; j < a.media.length; j++) {
      final x = a.media[j], y = b.media[j];
      if (x.type != y.type ||
          x.source != y.source ||
          x.label != y.label ||
          x.mimeType != y.mimeType) {
        return false;
      }
    }
  }
  return true;
}

bool _sameValue(Object a, Object b) {
  if (a is String && b is String) return a == b;
  return a is List && b is List && _sameStrings(a, b);
}

bool _sameStrings(List a, List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] is! String || b[i] is! String || a[i] != b[i]) return false;
  }
  return true;
}

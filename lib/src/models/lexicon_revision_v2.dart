import 'dart:convert';

import 'package:crypto/crypto.dart';

/// pipeline.v2.0 uses Python json.dumps(sort_keys=True, ensure_ascii=False,
/// separators=(',', ':')). Keep this separate from effective overlay revisions.
String lexiconContentRevisionV2(Map<String, Object?> entry) => sha256
    .convert(
      utf8.encode(
        _encode({
          for (final pair in entry.entries)
            if (pair.key != 'entry_id' && pair.key != 'revision')
              pair.key: pair.value,
        }),
      ),
    )
    .toString();

String _encode(Object? value) {
  if (value is Map<String, Object?>) {
    final keys = value.keys.toList()..sort(_unicodeOrder);
    return '{${keys.map((k) => '${_encode(k)}:${_encode(value[k])}').join(',')}}';
  }
  if (value is List) return '[${value.map(_encode).join(',')}]';
  if (value is double) return _float(value);
  if (value is String) {
    // Python's UTF-8 canonical bytes cannot represent an unpaired surrogate.
    if (utf8.decode(utf8.encode(value)) != value) {
      throw const FormatException('Unpaired surrogate in lexical content');
    }
  }
  return jsonEncode(value);
}

int _unicodeOrder(String a, String b) {
  final left = a.runes.iterator;
  final right = b.runes.iterator;
  while (left.moveNext()) {
    if (!right.moveNext()) return 1;
    final compared = left.current.compareTo(right.current);
    if (compared != 0) return compared;
  }
  return right.moveNext() ? -1 : 0;
}

String _float(double value) {
  if (!value.isFinite) throw const FormatException('Non-finite lexical number');
  if (value == 0) return value.isNegative ? '-0.0' : '0.0';
  final negative = value.isNegative ? '-' : '';
  final parts = value.abs().toString().split('e');
  final mantissa = parts.first;
  final decimal = mantissa.indexOf('.');
  var digits = mantissa.replaceAll('.', '');
  var exponent =
      (parts.length == 2 ? int.parse(parts.last) : 0) +
      (decimal == -1 ? mantissa.length : decimal) -
      1;
  while (digits.startsWith('0')) {
    digits = digits.substring(1);
    exponent--;
  }
  while (digits.length > 1 && digits.endsWith('0')) {
    digits = digits.substring(0, digits.length - 1);
  }
  if (exponent >= 16 || exponent < -4) {
    final tail = digits.length == 1 ? '' : '.${digits.substring(1)}';
    final sign = exponent < 0 ? '-' : '+';
    return '$negative${digits[0]}${tail}e$sign${exponent.abs().toString().padLeft(2, '0')}';
  }
  final point = exponent + 1;
  if (point <= 0) return '${negative}0.${'0' * -point}$digits';
  if (point >= digits.length) {
    return '$negative$digits${'0' * (point - digits.length)}.0';
  }
  return '$negative${digits.substring(0, point)}.${digits.substring(point)}';
}

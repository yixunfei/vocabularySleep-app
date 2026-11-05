import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';

// Frozen pre-fast-path implementation; independent of production helpers.
String frozenSanitize(String raw) {
  var text = raw;
  if (text.isEmpty) return '';

  text = text.replaceAll('\u0000', '');
  text = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  text = frozenDecode(text);
  text = text.replaceAll(RegExp(r'\\{2,}'), '\\');

  text = text.replaceAll(RegExp(r'[ \t]+'), ' ');
  text = text.split('\n').map((line) => line.trimRight()).join('\n').trim();
  text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return text;
}

String frozenDecode(String raw) {
  var text = raw;
  text = text
      .replaceAll(r'\\r\\n', r'\n')
      .replaceAll(r'\\n', r'\n')
      .replaceAll(r'\\r', r'\r')
      .replaceAll(r'\\t', r'\t')
      .replaceAll(r'\\\"', r'\"')
      .replaceAll(r"\\'", r"\'")
      .replaceAll(r'\\/', r'\/');

  return text.replaceAllMapped(RegExp(r'''\\([nrt"'/])'''), (match) {
    final code = match.group(1);
    return switch (code) {
      'n' => '\n',
      'r' => '\n',
      't' => ' ',
      '"' => '"',
      "'" => "'",
      '/' => '/',
      _ => match.group(0) ?? '',
    };
  });
}

void main() {
  test(
    'exact input reuse preserves escapes across eviction and long inputs',
    () {
      final cases = [
        r'\\\\n',
        r'\\n',
        r'\n',
        '\u0000',
        ' \t ',
        List.filled(5000, r'\\n').join(),
      ];
      for (var round = 0; round < 3; round++) {
        for (final raw in cases) {
          expect(sanitizeDisplayText(raw), frozenSanitize(raw));
          expect(
            sanitizeDisplayText(sanitizeDisplayText(raw)),
            frozenSanitize(frozenSanitize(raw)),
          );
        }
        for (var i = 0; i < 256; i++) {
          final raw = '$round/$i ${List.filled(400, 'word').join()}\n next';
          expect(sanitizeDisplayText(raw), frozenSanitize(raw));
        }
      }
    },
  );

  test('multiline fast path preserves every BMP line-ending character', () {
    for (var code = 0; code <= 0xffff; code++) {
      final char = String.fromCharCode(code);
      for (final raw in ['a$char\nb', 'a$char\n\nb', 'a\n$char\nb']) {
        expect(
          sanitizeDisplayText(raw),
          frozenSanitize(raw),
          reason: 'line-ending U+${code.toRadixString(16)}',
        );
      }
    }
  });

  test('fast cleaning preserves frozen rules for whitespace and escapes', () {
    final tokens = [
      '',
      'word',
      'two words',
      '  ',
      '\\',
      r'\n',
      r'\\n',
      r'\\\\n',
      r'\r\n',
      r'\t',
      r'\"',
      r"\'",
      r'\/',
      r'C:\Users',
      '\n',
      '\r',
      '\t',
      '\u0000',
      '\u000b',
      '\u000c',
      '\u0085',
      '\u00a0',
      '\u1680',
      '\u2000',
      '\u2028',
      '\u2029',
      '\u202f',
      '\u3000',
      '\ufeff',
      'ÄPFEL',
      'İ',
      '汉字',
      '😀',
    ];
    final random = Random(548);
    final cases = [
      'first\nsecond\nthird',
      '\\\u0000n',
      '\\\\\u0000n',
      'line\u00a0\nnext\u3000\n',
      for (var code = 0; code < 256; code++) String.fromCharCode(code),
      ...tokens,
      for (var i = 0; i < 10000; i++)
        List.generate(
          random.nextInt(15),
          (_) => tokens[random.nextInt(tokens.length)],
        ).join(),
    ];
    for (final raw in cases) {
      final expected = frozenSanitize(raw);
      expect(
        sanitizeDisplayText(raw),
        expected,
        reason: raw.codeUnits.toString(),
      );
      // Nested escapes deliberately can require more than one normalization.
      expect(
        sanitizeDisplayText(sanitizeDisplayText(raw)),
        frozenSanitize(expected),
      );
    }
  });
}

import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'test_support/frozen_field_key.dart' as frozen;

void main() {
  test('field keys retain frozen rules across cache churn and long inputs', () {
    final random = Random(583);
    final atoms = [
      'a',
      'Z',
      '_',
      '-',
      '!',
      ' ',
      '\t',
      '\n',
      '义',
      'é',
      '😀',
      '\u0000',
    ];
    final keys = <String>[
      ...frozen.frozenAliasKeys,
      ...frozen.legacyFieldLabels.keys,
      'Source_Entry',
      'source_entry',
      ' normalized_word ',
      '',
      ' \n ',
      'x' * 256,
      'x' * 257,
      '😀a!' * 1000,
      for (var n = 0; n < 5000; n++)
        List.generate(
          random.nextInt(40),
          (_) => atoms[random.nextInt(atoms.length)],
        ).join(),
    ];
    for (final key in [...keys, ...keys.reversed]) {
      for (final input in [key, key.toUpperCase(), ' $key ']) {
        expect(normalizeFieldKey(input), frozen.frozenNormalizeFieldKey(input));
        expect(normalizeFieldKey(input), frozen.frozenNormalizeFieldKey(input));
      }
    }
  });
}

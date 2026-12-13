import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';

void main() {
  test('matches 79 Python canonical UTF-8/float revision vectors', () {
    final vectors =
        jsonDecode(
              File(
                'test/fixtures/lexicon_revision_v2_vectors.json',
              ).readAsStringSync(),
            )
            as List;
    expect(vectors.length, 79);
    for (final vector in vectors) {
      final value =
          jsonDecode(vector['canonical'] as String) as Map<String, dynamic>;
      expect(
        lexiconContentRevisionV2({
          ...value,
          'entry_id': 'ignored',
          'revision': 'ignored',
        }),
        vector['sha256'],
        reason: vector['canonical'] as String,
      );
    }
  });

  test('rejects unpaired surrogates and nonfinite numbers', () {
    expect(
      () => lexiconContentRevisionV2({'x': String.fromCharCode(0xd800)}),
      throwsFormatException,
    );
    expect(
      () => lexiconContentRevisionV2({'x': double.infinity}),
      throwsFormatException,
    );
  });
}

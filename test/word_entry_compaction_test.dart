import 'dart:convert';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';

Object inspect(WordEntry word) => {
  'json': word.toJsonMap(),
  'meaning': word.displayMeaning,
  'summary': word.summaryMeaningText,
  'payload': word.toPayload().toJsonMap(),
  'playback': word.playbackFields.map((f) => f.toJsonMap()).toList(),
  'fields': [
    for (final f in word.fields)
      {
        'key': f.key,
        'label': f.label,
        'value': f.value,
        'style': [
          f.style.backgroundHex,
          f.style.borderHex,
          f.style.textHex,
          f.style.accentHex,
        ],
        'tags': f.tags,
        'media': f.media.map((m) => m.toJsonMap()).toList(),
      },
  ],
};

void main() {
  test('stable fields compact and subsequent copies preserve all content', () {
    final original = WordEntry.fromJsonMap({
      'word': 'alpha',
      'wordbookId': 1,
      'fields': [
        {'key': 'meaning', 'value': 'first meaning'},
        {
          'key': 'custom',
          'label': 'Custom',
          'value': ['a', 'b'],
        },
      ],
    });
    final compact = original.compactFieldStorage();
    expect(identical(original, compact), isFalse);
    expect(identical(compact, compact.compactFieldStorage()), isTrue);
    expect(inspect(compact), inspect(original));
    expect(
      inspect(compact.copyWith(meaning: 'changed')),
      inspect(original.copyWith(meaning: 'changed')),
    );
  });
  test(
    'raw fields and non-equivalent legacy overrides keep original storage',
    () {
      const raw = WordEntry(
        wordbookId: 1,
        word: 'a',
        rawFieldsJson: '[{"key":"meaning","value":"first"}]',
      );
      const override = WordEntry(
        wordbookId: 1,
        word: 'a',
        meaning: 'override',
        fields: [
          WordFieldItem(key: 'meaning', label: 'Meaning', value: 'first'),
        ],
      );
      expect(identical(raw.compactFieldStorage(), raw), isTrue);
      expect(identical(override.compactFieldStorage(), override), isTrue);
    },
  );
  test('mixed fields and copyWith variants match unmodified objects', () {
    final random = Random(559);
    var compacted = 0;
    final values = <Object>[
      'plain',
      ' spaced ',
      r'\\\\n',
      ['first', 'second'],
      [' a ', r'\\n'],
      {
        'nested': ['x', 'y'],
      },
      3,
    ];
    for (var i = 0; i < 2000; i++) {
      final original = WordEntry(
        id: i + 1,
        wordbookId: 3,
        word: 'word$i',
        primaryGloss: i % 5 == 0 ? 'gloss' : null,
        meaning: i % 7 == 0 ? 'legacy' : null,
        rawContent: 'raw',
        sourcePayloadJson: '{"id":$i}',
        fields: [
          for (var f = 0; f < 1 + random.nextInt(4); f++)
            WordFieldItem(
              key: f % 2 == 0 ? 'meaning' : 'CUSTOM',
              label: ' label ',
              value: values[random.nextInt(values.length)],
              style: WordFieldStyle(textHex: i % 3 == 0 ? ' #abc ' : ''),
              tags: i % 4 == 0 ? [' a ', 'a'] : [],
              media: i % 6 == 0
                  ? [
                      const WordFieldMediaItem(
                        type: WordFieldMediaType.link,
                        source: ' source ',
                        label: ' label ',
                      ),
                    ]
                  : [],
            ),
        ],
      );
      final candidate = i.isEven
          ? WordEntry.fromJsonMap(original.toJsonMap())
          : original;
      final compact = candidate.compactFieldStorage();
      if (!identical(candidate, compact)) compacted++;
      expect(
        jsonEncode(inspect(compact)),
        jsonEncode(inspect(candidate)),
        reason: 'original $i',
      );
      for (final changed in [false, true]) {
        WordEntry copy(WordEntry word) => word.copyWith(
          word: 'copy',
          meaning: changed ? 'replacement' : null,
          fields: changed
              ? [
                  const WordFieldItem(
                    key: 'examples',
                    label: 'Examples',
                    value: 'new',
                  ),
                ]
              : null,
        );
        expect(
          jsonEncode(inspect(copy(compact))),
          jsonEncode(inspect(copy(candidate))),
          reason: 'copy $i/$changed',
        );
      }
    }
    expect(compacted, greaterThan(100));
    expect(compacted, lessThan(2000));
  });
}

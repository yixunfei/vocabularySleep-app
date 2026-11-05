import 'dart:convert';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';

void main() {
  test('entry JSON failures retain legacy columns and raw-only content', () {
    for (final raw in ['', '{', 'null', '[]', '42']) {
      final word = WordEntry.fromMap({
        'id': 9,
        'wordbook_id': 2,
        'word': 'alpha',
        'meaning': 'legacy',
        'entry_json': raw,
        'extension_json': '{',
      });
      expect(word.id, 9);
      expect(word.displayMeaning, 'legacy');
    }
    final word = WordEntry.fromMap({
      'word': 'alpha',
      'entry_json': '{"raw_content":" preserved "}',
    });
    expect(word.rawContent, 'preserved');
  });

  test('public map decoding still honors JSON-encodable values', () {
    final word = WordEntry.fromJsonMap({
      'word': 'alpha',
      'fields': [
        {'key': 'meaning', 'value': _JsonText()},
      ],
    });
    expect(word.displayMeaning, 'converted');
  });

  test('decoded JSON fields match frozen parser across mixed payloads', () {
    final random = Random(554);
    final values = <Object?>[
      null,
      '',
      ' a ',
      r'\\n',
      42,
      true,
      ['one', 'two', null],
      {
        'nested': ['a', 'b'],
      },
      {'text': ' meaning '},
    ];
    for (var sample = 0; sample < 2000; sample++) {
      final input = <Object?>[
        if (sample % 3 == 0) null,
        if (sample % 5 == 0) 'ignored',
        for (var i = 0; i < random.nextInt(8); i++)
          {
            'key': [
              'meaning',
              'examples',
              'CUSTOM',
              '',
              'meaning',
            ][random.nextInt(5)],
            'label': sample % 2 == 0 ? ' Label ' : '',
            'value': values[random.nextInt(values.length)],
            'tags': sample % 7 == 0 ? [' x ', 'x', 3] : null,
            'style': sample % 11 == 0 ? 'invalid' : {'textHex': '#aabbcc'},
            'media': sample % 13 == 0
                ? [
                    null,
                    {'source': 'asset:test'},
                  ]
                : [],
          },
      ];
      final raw = jsonEncode(input);
      final expected = _legacyParse(raw).map((f) => f.toJsonMap()).toList();
      expect(
        parseDecodedFieldItems(
          jsonDecode(raw),
        ).map((f) => f.toJsonMap()).toList(),
        expected,
        reason: 'sample $sample',
      );
      expect(
        parseFieldItemsJson(raw).map((f) => f.toJsonMap()).toList(),
        expected,
      );
    }
    for (final raw in ['', '{', '{}', 'null', '1', '"text"']) {
      expect(parseFieldItemsJson(raw), isEmpty);
    }
  });
}

class _JsonText {
  String toJson() => 'converted';
}

// Frozen pre-554 parser: preserve normalization, ordering and malformed fallback.
List<WordFieldItem> _legacyParse(String raw) {
  if (raw.trim().isEmpty) return const [];

  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];

    final items = <WordFieldItem>[];
    for (final entry in decoded) {
      if (entry is! Map) continue;
      final key = normalizeFieldKey('${entry['key'] ?? ''}');
      if (key.isEmpty) continue;
      final label = '${entry['label'] ?? key}'.trim();
      final value = normalizeFieldValue(entry['value']);
      if (value == null) continue;

      items.add(
        WordFieldItem(
          key: key,
          label: label.isEmpty ? key : label,
          value: value,
          style: WordFieldStyle.fromJsonMap(entry['style']),
          tags:
              (entry['tags'] is List
                      ? (entry['tags'] as List)
                            .map((item) => '$item'.trim())
                            .where((item) => item.isNotEmpty)
                            .toList(growable: false)
                      : const <String>[])
                  .cast<String>(),
          media:
              (entry['media'] is List
                      ? (entry['media'] as List)
                            .map(WordFieldMediaItem.fromJsonMap)
                            .where((item) => item.source.trim().isNotEmpty)
                            .toList(growable: false)
                      : const <WordFieldMediaItem>[])
                  .cast<WordFieldMediaItem>(),
        ),
      );
    }
    return mergeFieldItems(items);
  } catch (_) {
    return const [];
  }
}

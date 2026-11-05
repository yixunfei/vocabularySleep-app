import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/models/word_field_equivalence.dart';
import 'test_support/frozen_word_field_merge.dart';

void main() {
  test(
    'merge and record pipelines retain frozen values, ordering and metadata',
    () {
      final random = Random(567);
      final keys = [
        'meaning',
        'examples',
        'Meaning',
        '释义',
        ' x!',
        '',
        'word',
        'usage',
      ];
      final values = <Object?>[
        null,
        '',
        ' a ',
        r'\\n',
        '1. one\n2. two',
        42,
        true,
        [' one ', null, r'\\t'],
        {'nested': 'value'},
      ];
      for (var sample = 0; sample < 3000; sample++) {
        final fields = [
          for (var i = 0; i < random.nextInt(12); i++)
            WordFieldItem(
              key: keys[random.nextInt(keys.length)],
              label: [' ', 'label', 'Label'][random.nextInt(3)],
              value: values[random.nextInt(values.length)] ?? '',
              style: WordFieldStyle(
                textHex: random.nextBool() ? ' #123456 ' : '',
                borderHex: random.nextBool() ? '#abcdef' : ' ',
              ),
              tags: random.nextBool() ? [] : [' a ', '', 'a', 'b'],
              media: random.nextBool()
                  ? []
                  : [
                      for (final source in [' a ', 'a', '', 'b'])
                        WordFieldMediaItem(
                          type: WordFieldMediaType.audio,
                          source: source,
                          label: ' test ',
                          mimeType: 'audio/test',
                        ),
                    ],
            ),
        ];
        expect(
          equivalentWordFields(
            mergeFieldItems(fields),
            frozenMergeFieldItems(fields),
          ),
          true,
          reason: 'merge $sample',
        );
        final record = <String, Object?>{
          for (final key in keys) key: values[random.nextInt(values.length)],
        };
        expect(
          equivalentWordFields(
            buildFieldItemsFromRecord(record),
            frozenBuildFieldItemsFromRecord(record),
          ),
          true,
          reason: 'record $sample',
        );
      }
    },
  );

  test(
    'empty results remain independent mutable lists and sorting stays in place',
    () {
      const field = WordFieldItem(key: 'meaning', label: '', value: 'value');
      final empty = mergeFieldItems([]);
      empty.add(field);
      expect(mergeFieldItems([]), isEmpty);
      final merged = mergeFieldItems([field]);
      merged.single.tags.add('tag');
      merged.single.media.add(
        const WordFieldMediaItem(
          type: WordFieldMediaType.audio,
          source: 'audio',
        ),
      );
      expect(field.tags, isEmpty);
      expect(field.media, isEmpty);
      expect(mergeFieldItems([field]).single.tags, isEmpty);
      final sortable = [field];
      expect(identical(orderFieldItems(sortable), sortable), true);
      expect(() => orderFieldItems(const []), throwsUnsupportedError);
    },
  );
}

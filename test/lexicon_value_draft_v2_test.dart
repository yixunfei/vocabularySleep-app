import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_value_draft_v2.dart';

void main() {
  test(
    'nested edits retain null, false, zero, integer precision and untouched data',
    () {
      final original = LexiconValueSlot(true, {
        'nested': [
          null,
          false,
          0,
          9007199254740993,
          {'text': '  spaced  '},
        ],
        'keep': {'unknown': []},
      });
      final root = LexiconValueDraftV2(original);
      final nested = LexiconValueDraftV2(
        LexiconValueSlot(true, (root.slot.value as Map)['nested']),
      );
      nested.move(4, 0);
      nested.child(3, LexiconValueSlot(true, 2));
      root.child('nested', nested.checked());
      expect((root.slot.value as Map)['nested'], [
        {'text': '  spaced  '},
        null,
        false,
        2,
        9007199254740993,
      ]);
      expect((root.slot.value as Map)['keep'], {'unknown': []});
      expect((original.value as Map)['nested'], [
        null,
        false,
        0,
        9007199254740993,
        {'text': '  spaced  '},
      ]);
    },
  );

  test('missing, explicit null and empty collections remain distinct', () {
    final draft = LexiconValueDraftV2(LexiconValueSlot(false, null));
    expect(draft.kind, LexiconValueKind.missing);
    draft.changeKind(LexiconValueKind.nullValue);
    expect(draft.checked().exists, true);
    draft.changeKind(LexiconValueKind.list);
    expect(draft.checked().value, []);
    draft.addItem(LexiconValueKind.nullValue);
    expect(draft.slot.value, [null]);
    draft.child(0, LexiconValueSlot(false, null));
    expect(draft.slot.value, []);
    draft.changeKind(LexiconValueKind.object);
    expect(draft.slot.value, {});
    draft.changeKind(LexiconValueKind.missing);
    expect(draft.checked().exists, false);
  });

  test(
    'rename, add and remove enforce uniqueness and protected fields without mutation on error',
    () {
      final draft = LexiconValueDraftV2(
        LexiconValueSlot(true, {'a': 1, 'b': 2}),
        objectOnly: true,
        reservedKeys: {'language', 'text'},
      );
      expect(() => draft.renameField('a', 'b'), throwsFormatException);
      expect(
        () => draft.addField('language', LexiconValueKind.text),
        throwsFormatException,
      );
      expect(
        () => draft.addField(' ', LexiconValueKind.text),
        throwsFormatException,
      );
      expect(
        () => draft.changeKind(LexiconValueKind.number),
        throwsFormatException,
      );
      expect(draft.slot.value, {'a': 1, 'b': 2});
      draft.renameField('a', 'new');
      expect((draft.slot.value as Map).keys, ['new', 'b']);
      draft.addField('extra', LexiconValueKind.object);
      draft.child('b', LexiconValueSlot(false, null));
      expect(draft.checked().value, {'new': 1, 'extra': {}});
    },
  );

  test(
    'numbers are explicit, finite and reject overflow; text never coerces',
    () {
      final draft = LexiconValueDraftV2(LexiconValueSlot(true, 0));
      draft.scalar('9007199254740993');
      expect(draft.slot.value, 9007199254740993);
      for (final value in [
        'NaN',
        '1e999',
        'true',
        '[]',
        '"2"',
        '9223372036854775808',
        '',
      ]) {
        expect(() => draft.scalar(value), throwsFormatException, reason: value);
        expect(draft.slot.value, 9007199254740993);
      }
      draft.changeKind(LexiconValueKind.text);
      draft.scalar('  42  ');
      expect(draft.slot.value, '  42  ');
    },
  );

  test(
    'invalid index, absent item kinds and excessive depth fail explicitly',
    () {
      final draft = LexiconValueDraftV2(LexiconValueSlot(true, [1]));
      expect(() => draft.move(0, 1), throwsRangeError);
      expect(
        () => draft.child(2, LexiconValueSlot(false, null)),
        throwsRangeError,
      );
      expect(
        () => draft.addItem(LexiconValueKind.missing),
        throwsFormatException,
      );
      Object? deep = 0;
      for (var i = 0; i < 34; i++) {
        deep = [deep];
      }
      expect(
        () => LexiconValueDraftV2(LexiconValueSlot(true, deep)).checked(),
        throwsFormatException,
      );
    },
  );
}

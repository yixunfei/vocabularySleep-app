import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/state/wordbook_page_cursor_store.dart';

void main() {
  List<WordEntry> page(int offset) => List.generate(
    60,
    (i) => WordEntry(
      id: offset + i + 1,
      sortIndex: (offset + i) ~/ 2,
      wordbookId: 7,
      word: 'word${offset + i}',
      fields: const [],
    ),
  );

  test('boundaries support either direction without retaining rows', () {
    final store = WordbookPageCursorStore();
    store.record(120, page(120));
    expect(store.find(7, 180, 60)?.wordId, 180);
    expect(store.find(7, 180, 60)?.before, isFalse);
    expect(store.find(7, 60, 60)?.wordId, 121);
    expect(store.find(7, 60, 60)?.before, isTrue);
    expect(store.find(7, 61, 60), isNull);
    expect(store.find(8, 180, 60), isNull);
    store.clear();
    expect(store.find(7, 60, 60), isNull);
    expect(store.length, 0);
  });

  test('LRU stays bounded and incomplete identities cannot become cursors', () {
    final store = WordbookPageCursorStore();
    for (var offset = 0; offset < 50000; offset += 60) {
      store.record(offset, page(offset));
      expect(store.length, lessThanOrEqualTo(64));
    }
    expect(store.find(7, 60, 60), isNull);
    store.clear();
    store.record(0, [
      const WordEntry(wordbookId: 7, word: 'unsaved', fields: []),
    ]);
    expect(store.length, 0);
  });
}

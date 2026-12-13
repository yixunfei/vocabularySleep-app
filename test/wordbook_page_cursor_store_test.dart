import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/state/wordbook_page_cursor_store.dart';

void main() {
  test('one scalar anchor is scope-bound, replaced and cleared', () {
    final store = WordbookPageCursorStore();
    store.recordAnchor(7, 1501, 1500);
    expect(store.findAnchor(7, 1480, 60), (wordId: 1501, beforeCount: 20));
    expect(store.findAnchor(7, 1500, 60), (wordId: 1501, beforeCount: 0));
    expect(store.findAnchor(7, 1440, 60), isNull);
    expect(store.findAnchor(7, 1501, 60), isNull);
    expect(store.findAnchor(8, 1480, 60), isNull);
    expect(store.findAnchor(7, 1480, 0), isNull);
    store.recordAnchor(7, 2001, 2000);
    expect(store.findAnchor(7, 1480, 60), isNull);
    store.clear();
    expect(store.findAnchor(7, 1980, 60), isNull);
    store.recordAnchor(7, 0, 2000);
    expect(store.findAnchor(7, 1980, 60), isNull);
  });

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

  test('reference scope overrides source wordbook for paging boundaries', () {
    final store = WordbookPageCursorStore();
    store.record(0, page(0), scopeWordbookId: 99);
    expect(store.find(99, 60, 60)!.wordbookId, 99);
    expect(store.find(1, 60, 60), isNull);
  });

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

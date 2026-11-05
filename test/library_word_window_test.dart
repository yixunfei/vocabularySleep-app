import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry_window.dart';
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';

void main() {
  test(
    'search identities and seeded pages stay independent of row hydration',
    () {
      WordEntry entry(int id) =>
          WordEntry(id: id, wordbookId: 1, word: '$id', fields: const []);
      final ids = List.generate(50000, (i) => 50000 - i);
      final seed = ids.take(60).map(entry).toList();
      final reads = <List<int>>[];
      final entries = IndexedWordEntries(
        orderedIds: ids,
        initialEntries: seed,
        loadIds: (page) {
          reads.add(page);
          return page.map(entry).toList();
        },
      );
      ids[0] = -1;
      seed.clear();
      expect(entries.indexForId(1), 49999);
      expect(entries.indexForId(-1), -1);
      expect(entries.first.id, 50000);
      expect(reads, isEmpty);
      for (final index in [49999, 120, 240, 360, 0, 49999]) {
        expect(entries[index].id, 50000 - index);
        expect(entries.retainedWordCount, lessThanOrEqualTo(240));
      }
      expect(reads.every((page) => page.length <= 60), isTrue);
      expect(reads.where((page) => page.first == 50000).length, 1);
    },
  );

  test(
    '50k random and reverse access stays bounded and preserves identity',
    () {
      final reads = <({int limit, int offset})>[];
      final window = WordEntryWindow(
        length: 50000,
        loadPage: ({required limit, required offset}) {
          reads.add((limit: limit, offset: offset));
          return List.generate(
            limit,
            (i) => WordEntry(
              id: offset + i + 1,
              wordbookId: 1,
              word: 'word ${offset + i}',
              fields: const [],
            ),
          );
        },
      );
      expect(reads, isEmpty);
      expect(window.length, 50000);
      for (final index in [
        49999,
        0,
        61,
        122,
        183,
        244,
        0,
        49999,
        122,
        121,
        60,
        59,
      ]) {
        expect(window[index].id, index + 1);
        expect(window.retainedWordCount, lessThanOrEqualTo(240));
      }
      expect(reads.every((r) => r.limit <= 60), isTrue);
      expect(reads.where((r) => r.offset == 0).length, greaterThan(1));
      final count = reads.length;
      expect(window[58].word, 'word 58');
      expect(reads.length, count);
      expect(() => window[-1], throwsRangeError);
      expect(() => window[50000], throwsRangeError);
      expect(() => window.length = 4, throwsUnsupportedError);
    },
  );

  test('query generations never share pages or mutable loader lists', () {
    final source = [const WordEntry(wordbookId: 1, word: 'first', fields: [])];
    final old = WordEntryWindow(
      length: 1,
      loadPage: ({required limit, required offset}) => source,
    );
    expect(old.single.word, 'first');
    source[0] = const WordEntry(wordbookId: 2, word: 'second', fields: []);
    final next = WordEntryWindow(
      length: 1,
      loadPage: ({required limit, required offset}) => source,
    );
    expect(next.single.word, 'second');
    expect(old.single.word, 'first');
  });

  test(
    'empty windows do not query and incomplete snapshots fail explicitly',
    () {
      var reads = 0;
      List<WordEntry> read({required int limit, required int offset}) {
        reads++;
        return [];
      }

      final empty = WordEntryWindow(length: 0, loadPage: read);
      expect(empty, isEmpty);
      expect(reads, 0);
      final incomplete = WordEntryWindow(length: 2, loadPage: read);
      expect(() => incomplete[0], throwsStateError);
      expect(incomplete.retainedWordCount, 0);
    },
  );
}

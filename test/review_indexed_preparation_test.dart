import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/review_session_preparation.dart';

void main() {
  final now = DateTime.utc(2026, 11, 12);
  for (final order in ReviewOrder.values) {
    test(
      'indexed $order preserves duplicate identity order and counts',
      () async {
        final ids = List.generate(2000, (i) => (i * 17) % 97 + 1);
        WordEntry word(int id) => WordEntry(
          id: id,
          wordbookId: 1,
          word: [' Apple ', 'apple', 'Banana', 'é', '中'][id % 5],
          rawContent: 'rich content $id',
        );
        WordMemoryProgress? progress(int id) => id % 4 == 0
            ? null
            : WordMemoryProgress(
                wordId: id,
                timesPlayed: id % 7 - 1,
                timesCorrect: id % 9 - 2,
                consecutiveCorrect: id % 3 - 1,
                nextReview: id.isEven
                    ? null
                    : now.add(Duration(seconds: id % 3 - 1)),
              );
        final expected = prepareReview(
          words: ids.map(word).toList(),
          order: order,
          now: now,
          progressFor: (w) => progress(w.id!),
        );
        var loadedRows = 0, projected = 0, allowRows = false;
        final source = IndexedWordEntries(
          orderedIds: ids,
          initialEntries: const [],
          loadIds: (page) {
            expect(allowRows, isTrue, reason: 'sorting must not read content');
            expect(page.length, lessThanOrEqualTo(60));
            loadedRows += page.length;
            return page.map(word).toList();
          },
          loadHeadwords: (page) {
            expect(page.length, lessThanOrEqualTo(512));
            projected += page.length;
            return page.map((id) => word(id).word).toList();
          },
          snapshotLoader: () => throw StateError('full snapshot forbidden'),
        );
        final actual = await prepareIndexedReviewAsync(
          words: source,
          order: order,
          now: now,
          progressForId: progress,
          isCurrent: () => true,
        );
        final result = actual!.words as IndexedWordEntries;
        expect(result.orderedIds, expected.words.map((w) => w.id));
        expect(actual.dueCount, expected.dueCount);
        expect(actual.trackedCount, expected.trackedCount);
        expect(loadedRows, 0);
        expect(projected, order == ReviewOrder.alphabetical ? ids.length : 0);
        allowRows = true;
        expect(result.take(20).map((w) => w.id), result.orderedIds.take(20));
        expect(loadedRows, 60);
        expect(source.retainedWordCount, 0);
        expect(result.retainedWordCount, 60);
      },
    );
  }

  test(
    '50k indexed source keeps full membership without decoding rows',
    () async {
      final ids = List.generate(50000, (i) => i + 1);
      final source = IndexedWordEntries(
        orderedIds: ids,
        initialEntries: const [],
        loadIds: (_) => throw StateError('row read forbidden'),
        snapshotLoader: () => throw StateError('full snapshot forbidden'),
      );
      final result = await prepareIndexedReviewAsync(
        words: source,
        order: ReviewOrder.source,
        now: now,
        progressForId: (_) => null,
        isCurrent: () => true,
      );
      expect((result!.words as IndexedWordEntries).orderedIds, ids);
      expect(result.dueCount, 50000);
      expect(result.trackedCount, 0);
      expect(source.retainedWordCount, 0);
    },
  );

  test('indexed capture cancels between chunks without row reads', () async {
    var reads = 0, valid = true;
    final result = await prepareIndexedReviewAsync(
      words: IndexedWordEntries(
        orderedIds: List.generate(3000, (i) => i + 1),
        initialEntries: const [],
        loadIds: (_) => throw StateError('row read forbidden'),
      ),
      order: ReviewOrder.weakFirst,
      now: now,
      progressForId: (_) {
        if (++reads == 600) valid = false;
        return null;
      },
      isCurrent: () => valid,
    );
    expect(result, isNull);
    expect(reads, 1024);
  });

  test('incomplete headword projection fails instead of partial ordering', () {
    return expectLater(
      prepareIndexedReviewAsync(
        words: IndexedWordEntries(
          orderedIds: [1, 2],
          initialEntries: const [],
          loadIds: (_) => throw StateError('row read forbidden'),
          loadHeadwords: (_) => ['one'],
        ),
        order: ReviewOrder.alphabetical,
        now: now,
        progressForId: (_) => null,
        isCurrent: () => true,
      ),
      throwsStateError,
    );
  });

  test(
    'reordered full snapshot retains full-loader semantics and duplicate IDs',
    () async {
      final full = [
        const WordEntry(id: 2, wordbookId: 1, word: 'b', rawContent: 'rich b'),
        const WordEntry(id: 1, wordbookId: 1, word: 'a', rawContent: 'rich a'),
        const WordEntry(id: 2, wordbookId: 1, word: 'b', rawContent: 'rich b'),
      ];
      final source = IndexedWordEntries(
        orderedIds: [2, 1, 2],
        initialEntries: const [],
        loadIds: (_) => throw StateError('lite read forbidden'),
        snapshotLoader: () async => full,
      );
      expect(
        (await source.reordered([1, 2, 0]).snapshot()).map((w) => w.rawContent),
        ['rich a', 'rich b', 'rich b'],
      );
      expect(() => source.reordered([0, 0, 1]), throwsArgumentError);
      expect(() => source.reordered([0, 1]), throwsArgumentError);
      expect(() => source.reordered([0, 1, 3]), throwsRangeError);
    },
  );
}

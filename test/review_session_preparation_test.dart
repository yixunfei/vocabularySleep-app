import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/review_session_preparation.dart';

void main() {
  final now = DateTime.utc(2026, 11, 6);
  final random = Random(593);
  for (final size in [0, 1, 2, 100, 2000]) {
    test(
      'all orders preserve frozen comparison and counts at size $size',
      () async {
        final words = List.generate(
          size,
          (i) => WordEntry(
            id: i % 4 == 0 ? null : i % 17,
            wordbookId: i % 3,
            word: [' Apple ', 'apple', 'Banana', 'banana', 'é', '中'][i % 6],
            rawContent: 'unique-$i',
          ),
        );
        final progress = <WordEntry, WordMemoryProgress?>{};
        for (final word in words) {
          progress[word] = random.nextInt(4) == 0
              ? null
              : WordMemoryProgress(
                  wordId: word.id ?? -1,
                  timesPlayed: random.nextInt(7) - 1,
                  timesCorrect: random.nextInt(9) - 2,
                  consecutiveCorrect: random.nextInt(3) - 1,
                  nextReview: random.nextBool()
                      ? null
                      : now.add(Duration(seconds: random.nextInt(3) - 1)),
                );
        }
        final original = List.of(words);
        for (final order in ReviewOrder.values) {
          var reads = 0;
          final actual = prepareReview(
            words: words,
            order: order,
            now: now,
            progressFor: (w) {
              reads++;
              return progress[w];
            },
          );
          final expected = _frozenOrder(words, order, now, (w) => progress[w]);
          expect(actual.words, orderedEquals(expected));
          final background = await prepareReviewAsync(
            words: words,
            order: order,
            now: now,
            progressFor: (w) => progress[w],
            isCurrent: () => true,
          );
          expect(background!.words, orderedEquals(expected));
          expect(background.dueCount, actual.dueCount);
          expect(background.trackedCount, actual.trackedCount);
          expect(words, orderedEquals(original));
          expect(reads, size);
          expect(
            actual.dueCount,
            words.where((w) => isPracticeReviewDue(progress[w], now)).length,
          );
          expect(
            actual.trackedCount,
            words.where((w) => (progress[w]?.timesPlayed ?? 0) > 0).length,
          );
        }
      },
    );
  }
  test('chunked capture rejects a revision change before publishing', () async {
    final words = List.generate(
      3000,
      (i) => WordEntry(id: i + 1, wordbookId: 1, word: 'w$i'),
    );
    var current = true, reads = 0;
    final result = await prepareReviewAsync(
      words: words,
      order: ReviewOrder.weakFirst,
      now: now,
      isCurrent: () => current,
      progressFor: (w) {
        reads++;
        if (reads == 600) current = false;
        return null;
      },
    );
    expect(result, isNull);
    expect(reads, lessThan(words.length));
  });
}

// Frozen PLAN592 comparator and due rule. Preserve ties/duplicate identity
// behavior independently of the optimized preparation implementation.
bool isPracticeReviewDue(WordMemoryProgress? progress, DateTime now) {
  if (progress == null ||
      progress.timesCorrect <= 0 ||
      progress.consecutiveCorrect <= 0) {
    return true;
  }
  return progress.nextReview == null || !progress.nextReview!.isAfter(now);
}

List<WordEntry> _frozenOrder(
  List<WordEntry> source,
  ReviewOrder order,
  DateTime now,
  WordMemoryProgress? Function(WordEntry) progressFor,
) {
  if (source.length <= 1) {
    return source;
  }

  final ordered = List<WordEntry>.from(source);
  final sourceIndex = <String, int>{
    for (var index = 0; index < source.length; index += 1)
      _entryKey(source[index]): index,
  };

  int compareBySource(WordEntry left, WordEntry right) {
    final leftIndex = sourceIndex[_entryKey(left)] ?? source.length;
    final rightIndex = sourceIndex[_entryKey(right)] ?? source.length;
    return leftIndex.compareTo(rightIndex);
  }

  int compareByDue(WordEntry left, WordEntry right) {
    final leftProgress = progressFor(left);
    final rightProgress = progressFor(right);
    final leftDue = isPracticeReviewDue(leftProgress, now);
    final rightDue = isPracticeReviewDue(rightProgress, now);
    if (leftDue != rightDue) {
      return leftDue ? -1 : 1;
    }

    final leftNext = leftProgress?.nextReview;
    final rightNext = rightProgress?.nextReview;
    if (leftNext == null && rightNext != null) {
      return -1;
    }
    if (leftNext != null && rightNext == null) {
      return 1;
    }
    if (leftNext != null && rightNext != null) {
      final nextOrder = leftNext.compareTo(rightNext);
      if (nextOrder != 0) {
        return nextOrder;
      }
    }

    return compareBySource(left, right);
  }

  int compareByWeakness(WordEntry left, WordEntry right) {
    final leftProgress = progressFor(left);
    final rightProgress = progressFor(right);
    final accuracyOrder = _accuracy(
      leftProgress,
    ).compareTo(_accuracy(rightProgress));
    if (accuracyOrder != 0) {
      return accuracyOrder;
    }

    final leftPlayed = leftProgress?.timesPlayed ?? 0;
    final rightPlayed = rightProgress?.timesPlayed ?? 0;
    if (leftPlayed != rightPlayed) {
      return rightPlayed.compareTo(leftPlayed);
    }

    return compareByDue(left, right);
  }

  switch (order) {
    case ReviewOrder.source:
      return ordered;
    case ReviewOrder.dueFirst:
      ordered.sort(compareByDue);
      return ordered;
    case ReviewOrder.weakFirst:
      ordered.sort(compareByWeakness);
      return ordered;
    case ReviewOrder.alphabetical:
      ordered.sort(
        (left, right) =>
            left.word.toLowerCase().compareTo(right.word.toLowerCase()),
      );
      return ordered;
  }
}

double _accuracy(WordMemoryProgress? progress) {
  if (progress == null || progress.timesPlayed <= 0) {
    return 0;
  }
  return (progress.timesCorrect / progress.timesPlayed).clamp(0.0, 1.0);
}

String _entryKey(WordEntry entry) {
  final id = entry.id;
  if (id != null && id > 0) {
    return 'id:$id';
  }
  return 'wordbook:${entry.wordbookId}:${entry.word.trim().toLowerCase()}';
}

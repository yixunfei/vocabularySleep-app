import 'package:flutter/foundation.dart';
import '../../models/indexed_word_entries.dart';
import '../../models/word_entry.dart';
import '../../models/word_memory_progress.dart';
import 'practice_support.dart';
import '../../services/learning/learning_performance_trace.dart';

enum ReviewOrder { source, dueFirst, weakFirst, alphabetical }

class ReviewPreparation {
  const ReviewPreparation(this.words, this.dueCount, this.trackedCount);
  final List<WordEntry> words;
  final int dueCount;
  final int trackedCount;
}

typedef _SortValue = ({
  bool due,
  DateTime? next,
  double accuracy,
  int played,
  Object key,
  String label,
});
typedef _Input = ({List<_SortValue> values, ReviewOrder order});
typedef _Result = ({List<int> indices, int dueCount, int trackedCount});

_SortValue _capture(
  WordEntry word,
  WordMemoryProgress? progress,
  DateTime now,
  ReviewOrder order,
) {
  return _captureMetadata(
    progress,
    now,
    key: order == ReviewOrder.dueFirst || order == ReviewOrder.weakFirst
        ? _entryKey(word)
        : 0,
    label: order == ReviewOrder.alphabetical ? word.word.toLowerCase() : '',
  );
}

_SortValue _captureMetadata(
  WordMemoryProgress? progress,
  DateTime now, {
  required Object key,
  required String label,
}) {
  final played = progress?.timesPlayed ?? 0;
  return (
    due: isPracticeReviewDue(progress, now),
    next: progress?.nextReview,
    accuracy: played <= 0
        ? 0.0
        : ((progress?.timesCorrect ?? 0) / played).clamp(0.0, 1.0),
    played: played,
    key: key,
    label: label,
  );
}

ReviewPreparation _materialize(List<WordEntry> words, _Result result) =>
    ReviewPreparation(
      List<WordEntry>.unmodifiable(result.indices.map((i) => words[i])),
      result.dueCount,
      result.trackedCount,
    );

ReviewPreparation prepareReview({
  required List<WordEntry> words,
  required ReviewOrder order,
  required DateTime now,
  required WordMemoryProgress? Function(WordEntry) progressFor,
}) => _materialize(
  words,
  _sortReview((
    values: words.map((w) => _capture(w, progressFor(w), now, order)).toList(),
    order: order,
  )),
);

/// Copy only compact sort metadata to the worker, not full 50k entry content.
/// Yield while capturing; a revision/visibility change rejects the whole read.
Future<ReviewPreparation?> prepareReviewAsync({
  required List<WordEntry> words,
  required ReviewOrder order,
  required DateTime now,
  required WordMemoryProgress? Function(WordEntry) progressFor,
  required bool Function() isCurrent,
}) => LearningPerformanceTrace.async('review.prepare', () async {
  if (!isCurrent()) return null;
  final source = List<WordEntry>.of(words, growable: false);
  final values = <_SortValue>[];
  for (var i = 0; i < source.length; i++) {
    if (i % 512 == 0) {
      await Future<void>.delayed(Duration.zero);
      if (!isCurrent()) return null;
    }
    values.add(_capture(source[i], progressFor(source[i]), now, order));
  }
  if (!isCurrent()) return null;
  final result = await compute(_sortReview, (values: values, order: order));
  if (!isCurrent()) return null;
  return _materialize(source, result);
});

/// Keep complete IDs and scalar sort values, never a complete entry list.
/// Source/revision checks cover every yield and the worker response.
Future<ReviewPreparation?> prepareIndexedReviewAsync({
  required IndexedWordEntries words,
  required ReviewOrder order,
  required DateTime now,
  required WordMemoryProgress? Function(int) progressForId,
  required bool Function() isCurrent,
}) => LearningPerformanceTrace.async('review.prepare_indexed', () async {
  if (!isCurrent()) return null;
  final ids = words.orderedIds;
  final values = <_SortValue>[];
  for (var offset = 0; offset < ids.length; offset += 512) {
    await Future<void>.delayed(Duration.zero);
    if (!isCurrent()) return null;
    final end = (offset + 512).clamp(0, ids.length);
    final labels = order == ReviewOrder.alphabetical
        ? words.headwordsAt([for (var i = offset; i < end; i++) i])
        : null;
    for (var i = offset; i < end; i++) {
      values.add(
        _captureMetadata(
          progressForId(ids[i]),
          now,
          key: ids[i],
          label: labels == null ? '' : labels[i - offset].toLowerCase(),
        ),
      );
    }
  }
  if (!isCurrent()) return null;
  final result = await compute(_sortReview, (values: values, order: order));
  if (!isCurrent()) return null;
  return ReviewPreparation(
    words.reordered(result.indices),
    result.dueCount,
    result.trackedCount,
  );
});

_Result _sortReview(_Input input) {
  final values = input.values, order = input.order;
  final indices = List<int>.generate(values.length, (i) => i);
  final dueCount = values.where((v) => v.due).length;
  final trackedCount = values.where((v) => v.played > 0).length;
  if (order == ReviewOrder.source || values.length <= 1) {
    return (indices: indices, dueCount: dueCount, trackedCount: trackedCount);
  }
  if (order == ReviewOrder.alphabetical) {
    indices.sort((a, b) => values[a].label.compareTo(values[b].label));
  } else {
    // Preserve the previous map's last occurrence for duplicate identities.
    final last = <Object, int>{
      for (var i = 0; i < values.length; i++) values[i].key: i,
    };
    final ranks = values.map((v) => last[v.key]!).toList(growable: false);
    int compareDue(int a, int b) {
      final left = values[a], right = values[b];
      if (left.due != right.due) return left.due ? -1 : 1;
      final leftNext = left.next, rightNext = right.next;
      if (leftNext == null && rightNext != null) return -1;
      if (leftNext != null && rightNext == null) return 1;
      if (leftNext != null && rightNext != null) {
        final next = leftNext.compareTo(rightNext);
        if (next != 0) return next;
      }
      return ranks[a].compareTo(ranks[b]);
    }

    indices.sort((a, b) {
      if (order == ReviewOrder.weakFirst) {
        final left = values[a], right = values[b];
        final accuracy = left.accuracy.compareTo(right.accuracy);
        if (accuracy != 0) return accuracy;
        final played = right.played.compareTo(left.played);
        if (played != 0) return played;
      }
      return compareDue(a, b);
    });
  }
  return (indices: indices, dueCount: dueCount, trackedCount: trackedCount);
}

Object _entryKey(WordEntry entry) {
  final id = entry.id;
  if (id != null && id > 0) return id;
  return 'wordbook:${entry.wordbookId}:${entry.word.trim().toLowerCase()}';
}

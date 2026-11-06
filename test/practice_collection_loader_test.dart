import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/practice_collection_entries.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_collection_loader.dart';

PracticeCollectionEntries value({bool Function()? current}) =>
    PracticeCollectionEntries(
      wordbookId: 1,
      taskWords: const [],
      favoriteWords: const [],
      isCurrent: current ?? () => true,
    );

void main() {
  testWidgets('refreshes coalesce behind one read and discard old success', (
    tester,
  ) async {
    final reads = <Completer<PracticeCollectionEntries?>>[];
    final loader = PracticeCollectionLoader(() {
      final next = Completer<PracticeCollectionEntries?>();
      reads.add(next);
      return next.future;
    });
    addTearDown(loader.dispose);
    loader.setVisible(true);
    expect(reads, isEmpty);
    await tester.pump(Duration.zero);
    for (var i = 0; i < 10; i++) {
      loader.refresh();
    }
    await tester.pump(Duration.zero);
    expect(reads, hasLength(1));
    reads.first.complete(value());
    await tester.pump(Duration.zero);
    expect(loader.value, isNull);
    expect(reads, hasLength(2));
    final latest = value();
    reads.last.complete(latest);
    await tester.pump(Duration.zero);
    expect(loader.value, same(latest));
  });
  testWidgets('hidden and disposed readers ignore late errors', (tester) async {
    final first = Completer<PracticeCollectionEntries?>();
    final last = Completer<PracticeCollectionEntries?>();
    var calls = 0;
    final loader = PracticeCollectionLoader(
      () => ++calls == 1 ? first.future : last.future,
    );
    loader.setVisible(true);
    await tester.pump(Duration.zero);
    loader.setVisible(false);
    first.completeError(StateError('late'));
    await tester.pump(const Duration(seconds: 2));
    expect(calls, 1);
    expect(loader.failed, isFalse);
    loader.setVisible(true);
    await tester.pump(Duration.zero);
    expect(calls, 2);
    loader.dispose();
    last.completeError(StateError('disposed'));
    await tester.pump(Duration.zero);
  });
  testWidgets('null retries, current error waits for explicit retry', (
    tester,
  ) async {
    var calls = 0;
    final loader = PracticeCollectionLoader(() async {
      calls++;
      if (calls == 1) return null;
      if (calls == 2) throw StateError('current');
      return value();
    });
    addTearDown(loader.dispose);
    loader.setVisible(true);
    await tester.pump(Duration.zero);
    await tester.pump(const Duration(seconds: 1));
    expect(loader.failed, isTrue);
    await tester.pump(const Duration(seconds: 3));
    expect(calls, 2);
    loader.refresh();
    await tester.pump(Duration.zero);
    expect(loader.failed, isFalse);
    expect(loader.value, isNotNull);
  });
  testWidgets(
    'invalid result never publishes; published result can invalidate',
    (tester) async {
      var current = false, calls = 0;
      final loader = PracticeCollectionLoader(() async {
        calls++;
        return value(current: () => current);
      });
      addTearDown(loader.dispose);
      loader.setVisible(true);
      await tester.pump(Duration.zero);
      expect(loader.value, isNull);
      current = true;
      await tester.pump(const Duration(seconds: 1));
      expect(loader.value, isNotNull);
      current = false;
      loader.check();
      expect(loader.value, isNull);
      loader.setVisible(false);
      await tester.pump(const Duration(seconds: 3));
      expect(calls, 2);
    },
  );
}

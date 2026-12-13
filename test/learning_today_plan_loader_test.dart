import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan_loader.dart';

LearningTodayPlan plan({
  int revision = 0,
  bool due = false,
  int overflow = 0,
  int scope = 0,
}) => LearningTodayPlan(
  wordbookId: 1,
  generatedAt: DateTime(2026, 11, 6),
  revision: revision,
  scopeRevision: scope,
  newCompleted: 0,
  reviewCompleted: 0,
  overflowCount: overflow,
  due: [if (due) const WordEntry(id: 1, wordbookId: 1, word: 'one')],
  fresh: [if (!due) const WordEntry(id: 1, wordbookId: 1, word: 'one')],
  goalScopeMismatch: false,
);

void main() {
  testWidgets(
    'refreshes merge behind one active read and discard old success',
    (tester) async {
      final calls = <Completer<LearningTodayPlan?>>[];
      final loader = LearningTodayPlanLoader(() {
        final next = Completer<LearningTodayPlan?>();
        calls.add(next);
        return next.future;
      });
      addTearDown(loader.dispose);
      loader.setVisible(true);
      expect(calls, isEmpty);
      await tester.pump(Duration.zero);
      expect(calls, hasLength(1));
      for (var i = 0; i < 10; i++) {
        loader.refresh();
      }
      await tester.pump(Duration.zero);
      expect(calls, hasLength(1));
      calls.first.complete(plan());
      await tester.pump(Duration.zero);
      expect(loader.plan, isNull);
      expect(calls, hasLength(2));
      final fresh = plan(revision: 1);
      calls.last.complete(fresh);
      await tester.pump(Duration.zero);
      expect(loader.plan, same(fresh));
      expect(loader.busy, false);
    },
  );

  testWidgets('hidden stale errors do not publish or trigger reads', (
    tester,
  ) async {
    final old = Completer<LearningTodayPlan?>();
    var reads = 0;
    final loader = LearningTodayPlanLoader(
      () => ++reads == 1 ? old.future : Future.value(plan()),
    );
    addTearDown(loader.dispose);
    loader.setVisible(true);
    await tester.pump(Duration.zero);
    loader.setVisible(false);
    old.completeError(StateError('obsolete'));
    await tester.pump(const Duration(seconds: 5));
    expect(reads, 1);
    expect(loader.failed, false);
    loader.setVisible(true);
    await tester.pump(Duration.zero);
    expect(reads, 2);
    expect(loader.plan, isNotNull);
  });

  testWidgets('null retries at most once per second and hides cancel retries', (
    tester,
  ) async {
    var reads = 0;
    final loader = LearningTodayPlanLoader(() async {
      reads++;
      return null;
    });
    addTearDown(loader.dispose);
    loader.setVisible(true);
    await tester.pump(Duration.zero);
    expect(reads, 1);
    await tester.pump(const Duration(milliseconds: 999));
    expect(reads, 1);
    await tester.pump(const Duration(milliseconds: 1));
    expect(reads, 2);
    loader.setVisible(false);
    await tester.pump(const Duration(seconds: 5));
    expect(reads, 2);
  });

  testWidgets(
    'start serializes double clicks and requires changed preview review',
    (tester) async {
      var current = plan();
      Completer<LearningTodayPlan?>? gate;
      var reads = 0, launches = 0;
      LearningTodayPlan? launched;
      final loader = LearningTodayPlanLoader(() {
        reads++;
        return gate?.future ?? Future.value(current);
      });
      addTearDown(loader.dispose);
      loader.setVisible(true);
      await tester.pump(Duration.zero);
      final shown = loader.plan;
      void launch(LearningTodayPlan p) {
        launches++;
        launched = p;
      }

      gate = Completer<LearningTodayPlan?>();
      final first = loader.start(launch);
      await loader.start(launch);
      expect(reads, 2);
      gate.complete(plan(revision: 1));
      await first;
      expect(launches, 0);
      expect(loader.changed, true);
      expect(loader.plan!.revision, 1);
      current = loader.plan!;
      gate = null;
      await loader.start(launch);
      expect(launches, 1);
      expect(launched, same(current));
      expect(launched, isNot(same(shown)));
    },
  );

  testWidgets('errors need retry, disposal suppresses pending launch', (
    tester,
  ) async {
    var fail = true;
    Completer<LearningTodayPlan?>? gate;
    final loader = LearningTodayPlanLoader(() async {
      if (fail) throw StateError('read');
      return gate == null ? plan() : await gate.future;
    });
    loader.setVisible(true);
    await tester.pump(Duration.zero);
    expect(loader.failed, true);
    fail = false;
    loader.refresh();
    await tester.pump(Duration.zero);
    expect(loader.failed, false);
    gate = Completer<LearningTodayPlan?>();
    var launches = 0;
    final start = loader.start((_) => launches++);
    loader.dispose();
    gate.complete(plan());
    await start;
    expect(launches, 0);
  });

  for (final (label, changedPlan) in [
    ('due and new split', plan(due: true)),
    ('review overflow', plan(overflow: 1)),
    ('loaded book scope', plan(scope: 1)),
  ]) {
    testWidgets('start refreshes changed $label with the same queue', (
      tester,
    ) async {
      var current = plan();
      final loader = LearningTodayPlanLoader(() async => current);
      addTearDown(loader.dispose);
      loader.setVisible(true);
      await tester.pump(Duration.zero);
      expect(
        loader.plan!.queue.map((w) => w.id),
        changedPlan.queue.map((w) => w.id),
      );

      current = changedPlan;
      LearningTodayPlan? launched;
      await loader.start((value) => launched = value);
      expect(launched, isNull);
      expect(loader.plan, same(changedPlan));
      expect(loader.changed, isTrue);

      await loader.start((value) => launched = value);
      expect(launched, same(changedPlan));
    });
  }
}

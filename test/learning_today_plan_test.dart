import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_today_plan_card.dart';

final now = DateTime(2026, 10, 31, 12);
WordEntry word(int id) =>
    WordEntry(id: id, wordbookId: 1, word: 'word$id', fields: const []);
LearningGoal goal({int fresh = 2, int review = 2, int? book}) => LearningGoal(
  targetWordCount: 100,
  deadline: DateTime(2026, 12),
  createdAt: DateTime(2026, 10),
  dailyNewQuota: fresh,
  dailyReviewLimit: review,
  scopeWordbookId: book,
);
LearningTodayPlan plan({
  Map<int, WordMemoryProgress> progress = const {},
  Map<int, int> counts = const {},
  LearningGoal? target,
  DateTime? time,
  List<WordEntry>? scope,
  int revision = 0,
}) => buildLearningTodayPlan(
  wordbookId: 1,
  scope: scope ?? List.generate(8, (i) => word(i + 1)),
  progress: progress,
  todayAnswerCounts: counts,
  now: time ?? now,
  revision: revision,
  goal: target,
);

class PlanState extends ChangeNotifier implements AppState {
  LearningTodayPlan? result;
  bool fail = false;
  @override
  Future<LearningTodayPlan?> learningTodayPlanAsync({DateTime? now}) async =>
      learningTodayPlan(now: now);

  @override
  LearningTodayPlan? learningTodayPlan({DateTime? now}) {
    if (fail) throw StateError('injected read failure');
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('no goal defaults to ten new words and immutable unique queue', () {
    final result = plan(scope: [word(1), word(1), word(2)]);
    expect(result.queue.map((e) => e.id), [1, 2]);
    expect(() => result.queue.clear(), throwsUnsupportedError);
  });
  test('overdue first, review overflow independent from fresh quota', () {
    final result = plan(
      target: goal(review: 1),
      progress: {
        1: WordMemoryProgress(
          wordId: 1,
          timesPlayed: 4,
          timesCorrect: 3,
          consecutiveCorrect: 3,
          nextReview: now.subtract(const Duration(days: 1)),
        ),
        2: const WordMemoryProgress(wordId: 2, timesPlayed: 2),
      },
    );
    expect(result.queue.map((e) => e.id), [2, 3, 4]);
    expect(result.overflowCount, 1);
  });
  test(
    'repeated positions consume a single new slot and never requeue today',
    () {
      final result = plan(
        target: goal(),
        counts: {1: 3},
        progress: {1: const WordMemoryProgress(wordId: 1, timesPlayed: 3)},
      );
      expect(result.newCompleted, 1);
      expect(result.fresh.map((e) => e.id), [2]);
      expect(result.due, isEmpty);
    },
  );
  test('exhausted review cap is not interpreted as unlimited', () {
    final result = plan(
      target: goal(review: 1, fresh: 0),
      counts: {1: 2},
      progress: {
        1: const WordMemoryProgress(wordId: 1, timesPlayed: 5),
        2: const WordMemoryProgress(wordId: 2, timesPlayed: 3),
      },
    );
    expect(result.reviewCompleted, 1);
    expect(result.queue, isEmpty);
    expect(result.overflowCount, 1);
  });
  test('unlimited reviews, disabled new words and goal scope mismatch', () {
    final p = {1: const WordMemoryProgress(wordId: 1, timesPlayed: 1)};
    expect(
      plan(target: goal(review: 0, fresh: 0), progress: p).queue.length,
      1,
    );
    final other = plan(target: goal(book: 2), progress: p);
    expect(other.goalScopeMismatch, isTrue);
    expect(other.queue, isEmpty);
  });
  test('legacy committed progress without events consumes one review slot', () {
    final result = plan(
      target: goal(review: 1),
      progress: {
        1: WordMemoryProgress(wordId: 1, timesPlayed: 3, lastPlayed: now),
        2: const WordMemoryProgress(wordId: 2, timesPlayed: 2),
      },
    );
    expect(result.reviewCompleted, 1);
    expect(result.newCompleted, 0);
    expect(result.due, isEmpty);
    expect(result.overflowCount, 1);
    expect(result.queue.any((e) => e.id == 1), false);
  });

  test('next day restores quota, goal changes alter queue', () {
    expect(
      plan(
        target: goal(fresh: 1),
        counts: {1: 1},
        progress: {1: const WordMemoryProgress(wordId: 1, timesPlayed: 1)},
      ).fresh,
      isEmpty,
    );
    expect(
      plan(
        target: goal(fresh: 1),
        time: DateTime(2026, 11, 1),
        progress: {1: const WordMemoryProgress(wordId: 1, timesPlayed: 1)},
      ).fresh.map((e) => e.id),
      [2],
    );
    expect(plan(target: goal(fresh: 3)).fresh.length, 3);
  });
  testWidgets(
    'today plan explains the displayed queue and refuses stale dates and scopes',
    (tester) async {
      final state = PlanState()
        ..result = plan(
          target: goal(review: 1),
          progress: {
            1: const WordMemoryProgress(wordId: 1, timesPlayed: 2),
            2: const WordMemoryProgress(wordId: 2, timesPlayed: 2),
          },
        );
      final shown = state.result;
      LearningTodayPlan? launched;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PracticeTodayPlanCard(
              state: state,
              i18n: AppI18n('en'),
              onStart: (p) => launched = p,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Explain this plan'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This plan includes 1 due words and 2 new words. Another 1 due words are beyond this plan’s limit.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('practice-today-start')));
      await tester.pumpAndSettle();
      expect(identical(launched, shown), isTrue);
      launched = null;
      state.result = plan(time: DateTime(2026, 11, 1), target: goal(fresh: 1));
      await tester.tap(find.byTooltip('Explain this plan'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.text('The plan changed. Review it and start again.'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Explain this plan'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This plan includes 0 due words and 1 new words. Another 0 due words are beyond this plan’s limit.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(launched, isNull);
      state.result = plan(target: goal(book: 2), revision: 1);
      await tester.tap(find.byKey(const ValueKey('practice-today-start')));
      await tester.pumpAndSettle();
      expect(launched, isNull);
      expect(
        find.text(AppI18n('en').t('practice.today.mismatch')),
        findsOneWidget,
      );
      expect(find.byTooltip('Explain this plan'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('practice-today-start')),
            )
            .onPressed,
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    },
  );
  testWidgets('read failure is retryable and never starts an empty plan', (
    tester,
  ) async {
    final state = PlanState()
      ..result = plan()
      ..fail = true;
    var launches = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PracticeTodayPlanCard(
            state: state,
            i18n: AppI18n('en'),
            onStart: (_) => launches++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Today’s plan could not be loaded. Please retry.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('practice-today-start')),
          )
          .onPressed,
      isNull,
    );
    state.fail = false;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('practice-today-start')));
    await tester.pumpAndSettle();
    expect(launches, 1);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });

  testWidgets('seven languages fit 375dp with enlarged text and 48dp action', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = PlanState()..result = plan();
    for (final locale in ['zh', 'en', 'ja', 'de', 'fr', 'es', 'ru']) {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
            child: Scaffold(
              body: SingleChildScrollView(
                child: PracticeTodayPlanCard(
                  state: state,
                  i18n: AppI18n(locale),
                  onStart: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: locale);
      expect(
        tester
            .getSize(find.byKey(const ValueKey('practice-today-start')))
            .height,
        greaterThanOrEqualTo(48),
      );
    }
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_today_plan_card.dart';

class VisibilityPlanState extends ChangeNotifier implements AppState {
  int reads = 0;
  int revision = 0;
  bool fail = false;
  Completer<void>? readGate;
  @override
  Future<LearningTodayPlan?> learningTodayPlanAsync({DateTime? now}) async {
    final plan = learningTodayPlan(now: now);
    await readGate?.future;
    return plan;
  }

  @override
  LearningTodayPlan? learningTodayPlan({DateTime? now}) {
    reads++;
    if (fail) throw StateError('read failed');
    return LearningTodayPlan(
      wordbookId: 1,
      generatedAt: DateTime(2026, 11, 5),
      revision: revision,
      newCompleted: 0,
      reviewCompleted: 0,
      overflowCount: 0,
      due: [],
      fresh: [const WordEntry(id: 1, wordbookId: 1, word: 'one')],
      goalScopeMismatch: false,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('a dialog blocks launching an in-flight plan', (tester) async {
    final state = VisibilityPlanState();
    final navigator = GlobalKey<NavigatorState>();
    var launched = false;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: Scaffold(
          body: PracticeTodayPlanCard(
            state: state,
            i18n: AppI18n('en'),
            onStart: (_) => launched = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(PracticeTodayPlanCard));
    final gate = state.readGate = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('practice-today-start')));
    await tester.pump();
    final reads = state.reads;
    showDialog<void>(
      context: context,
      builder: (_) => const AlertDialog(title: Text('cover')),
    );
    await tester.pumpAndSettle();
    state.readGate = null;
    gate.complete();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 1));
    expect(state.reads, reads);
    final button = tester.widget<FilledButton>(
      find.byKey(const ValueKey('practice-today-start')),
    );
    expect(button.onPressed, isNull);
    expect(launched, isFalse);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('practice-today-start')));
    await tester.pumpAndSettle();
    expect(launched, isTrue);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });

  testWidgets(
    'opaque route suppresses hidden reads and return refreshes launch',
    (tester) async {
      final state = VisibilityPlanState();
      final revision = ValueNotifier(0);
      final navigator = GlobalKey<NavigatorState>();
      LearningTodayPlan? launched;
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: Scaffold(
            body: ValueListenableBuilder<int>(
              valueListenable: revision,
              builder: (_, _, _) => PracticeTodayPlanCard(
                state: state,
                i18n: AppI18n('en'),
                onStart: (p) => launched = p,
              ),
            ),
          ),
        ),
      );
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('cover')),
        ),
      );
      await tester.pumpAndSettle();
      final reads = state.reads;
      for (var i = 0; i < 5; i++) {
        state.revision++;
        revision.value++;
        await tester.pump();
      }
      expect(state.reads, reads);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(state.reads, greaterThan(reads));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('practice-today-start')));
      await tester.pumpAndSettle();
      expect(launched?.revision, 5);
      await tester.pumpWidget(const SizedBox());
      revision.dispose();
      state.dispose();
    },
  );

  testWidgets(
    'initially disabled card waits and recovers visible read failure',
    (tester) async {
      final state = VisibilityPlanState()..fail = true;
      final enabled = ValueNotifier(false);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: enabled,
              builder: (_, active, _) => TickerMode(
                enabled: active,
                child: PracticeTodayPlanCard(
                  state: state,
                  i18n: AppI18n('en'),
                  onStart: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(state.reads, 0);
      enabled.value = true;
      await tester.pump();
      await tester.pump(Duration.zero);
      await tester.pumpAndSettle();
      expect(state.reads, greaterThan(0));
      enabled.value = false;
      await tester.pump();
      state.fail = false;
      enabled.value = true;
      await tester.pump();
      await tester.pump(Duration.zero);
      await tester.pumpAndSettle();
      final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('practice-today-start')),
      );
      expect(button.onPressed, isNotNull);
      await tester.pumpWidget(const SizedBox());
      enabled.dispose();
      state.dispose();
    },
  );
}

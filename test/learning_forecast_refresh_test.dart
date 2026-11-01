import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/models/wordbook.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_progress_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_learning_goal_section.dart';

class _ClockedGoalState extends ChangeNotifier implements AppState {
  DateTime day = DateTime(2026, 12, 31);
  int reads = 0;
  @override
  LearningGoal? get learningGoal => null;
  @override
  Wordbook get selectedWordbook => const Wordbook(
    id: 1,
    name: 'Calendar book',
    path: 'custom:calendar',
    wordCount: 7,
    createdAt: null,
  );
  @override
  LearningProgressReport get learningGoalProgressReport {
    reads++;
    return LearningProgressReport(
      generatedAt: day,
      currentStreakDays: 0,
      laneDistribution: const LaneDistribution(newCount: 7),
      dueToday: 1,
      dueNext7Days: const [1, 2, 3, 4, 5, 6, 7],
      reviewedToday: 0,
      masteredTowardGoal: 0,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _ClockedGoalState state;
  setUp(() => state = _ClockedGoalState());
  tearDown(() => state.dispose());
  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const Scaffold(body: Text('Covered')),
                      ),
                    ),
                    child: const Text('Cover'),
                  ),
                  PracticeLearningGoalSection(
                    state: state,
                    i18n: AppI18n('en'),
                    onChooseWordbook: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Due over the next seven days'));
    await tester.pumpAndSettle();
    expect(find.text('Today · 12/31'), findsOneWidget);
  }

  testWidgets(
    'visible forecast rolls into the new year without a practice event',
    (tester) async {
      await mount(tester);
      state.day = DateTime(2027, 1, 1);
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('Today · 1/1'), findsOneWidget);
      expect(find.text('1/6'), findsOneWidget);
      expect(find.text('Today · 12/31'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'resuming refreshes the forecast and background polling stays quiet',
    (tester) async {
      await mount(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final reads = state.reads;
      state.day = DateTime(2027, 1, 1);
      await tester.pump(const Duration(minutes: 1));
      expect(state.reads, reads);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('Today · 1/1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('covered forecast avoids aggregation until the route returns', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.text('Cover'));
    await tester.pumpAndSettle();
    final reads = state.reads;
    state.day = DateTime(2027, 1, 1);
    await tester.pump(const Duration(minutes: 1));
    expect(state.reads, reads);
    Navigator.of(tester.element(find.text('Covered'))).pop();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('Today · 1/1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

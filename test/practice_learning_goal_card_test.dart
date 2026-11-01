import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_progress_service.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/learning_goal_setup_sheet.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_learning_goal_card.dart';

LearningProgressReport _report({
  int streak = 3,
  int dueToday = 12,
  int mastered = 120,
  int newCount = 400,
  int learning = 60,
  int familiar = 40,
  int reviewed = 15,
}) {
  return LearningProgressReport(
    generatedAt: DateTime(2026, 10, 7, 12),
    currentStreakDays: streak,
    laneDistribution: LaneDistribution(
      newCount: newCount,
      learningCount: learning,
      familiarCount: familiar,
      masteredCount: mastered,
    ),
    dueToday: dueToday,
    dueNext7Days: const <int>[12, 8, 6, 4, 3, 2, 1],
    reviewedToday: reviewed,
    masteredTowardGoal: mastered,
  );
}

LearningGoal _goal({int target = 600}) {
  return LearningGoal(
    targetWordCount: target,
    deadline: DateTime(2026, 12, 31),
    createdAt: DateTime(2026, 10, 1),
    dailyNewQuota: 20,
    dailyReviewLimit: 100,
  );
}

Widget _wrap(Widget child) {
  return MaterialApp(
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );
}

void main() {
  final i18n = AppI18n('en');

  testWidgets('goal card shows empty state with set-goal action', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        PracticeLearningGoalCard(
          i18n: i18n,
          goal: null,
          report: _report(),
          scopeDescription: 'Current wordbook: test book',
          unavailableMessage: '',
          dailyNewTarget: 0,
          onEditGoal: () {},
          onClearGoal: () {},
        ),
      ),
    );

    expect(find.text('Learning goal & progress'), findsOneWidget);
    expect(find.text('Set goal'), findsOneWidget);
    expect(find.textContaining('No learning goal yet'), findsOneWidget);
  });

  testWidgets('goal card shows progress, streak, due and lanes', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        PracticeLearningGoalCard(
          i18n: i18n,
          goal: _goal(),
          report: _report(),
          scopeDescription: 'Current wordbook: test book',
          unavailableMessage: '',
          dailyNewTarget: 20,
          onEditGoal: () {},
          onClearGoal: () {},
        ),
      ),
    );

    expect(find.text('Mastered 120/600 words'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Global day streak'), findsOneWidget);
    expect(find.text('Due today'), findsOneWidget);
    expect(find.text('Daily new target'), findsOneWidget);
    expect(find.textContaining('New 400'), findsOneWidget);
    expect(find.textContaining('Mastered 120'), findsWidgets);
    expect(find.text('Edit goal'), findsOneWidget);
  });

  testWidgets('wizard walks 3 steps and saves a goal', (tester) async {
    LearningGoal? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () async {
                saved = await showModalBottomSheet<LearningGoal>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => LearningGoalSetupSheet(i18n: i18n),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Set learning goal'), findsOneWidget);
    expect(find.textContaining('Step 1 of 3'), findsOneWidget);

    // 第 1 步：默认 600，直接下一步。
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Step 2 of 3'), findsOneWidget);

    // 第 2 步：默认 30 天，下一步。
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Step 3 of 3'), findsOneWidget);
    expect(find.textContaining('Master 600 words in 30 days'), findsOneWidget);

    // 第 3 步：保存。
    await tester.tap(find.text('Save goal'));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.targetWordCount, 600);
    expect(saved!.dailyNewQuota, 20);
    expect(saved!.isValid, isTrue);
  });

  testWidgets('wizard back returns to previous step', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LearningGoalSetupSheet(i18n: i18n)),
      ),
    );

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Step 2 of 3'), findsOneWidget);

    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Step 1 of 3'), findsOneWidget);
  });

  testWidgets('wizard cancel returns no goal', (tester) async {
    LearningGoal? saved = _goal(target: 1);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () async {
                saved = await showModalBottomSheet<LearningGoal>(
                  context: context,
                  builder: (_) => LearningGoalSetupSheet(i18n: i18n),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(saved, isNull);
  });
}

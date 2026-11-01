import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/learning_goal_setup_sheet.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_page.dart';

import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  late LearningGoal original;
  final i18n = AppI18n('en');
  final steps = [
    (name: 'target', min: 10, max: 100000),
    (name: 'deadline', min: 1, max: 3650),
    (name: 'quota', min: 1, max: 500),
  ];

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PracticeRecoveryHarness();
    await h.setUp();
    await h.state.init();
    await h.state.selectWordbook(
      h.state.wordbooks.firstWhere((b) => b.id == h.words.first.wordbookId),
    );
    final now = DateTime.now();
    original = LearningGoal(
      targetWordCount: 600,
      deadline: now.add(const Duration(days: 20, hours: 23)),
      createdAt: now.subtract(const Duration(days: 7)),
      dailyNewQuota: 20,
      dailyReviewLimit: 17,
      scopeWordbookId: h.words.first.wordbookId,
    );
    h.state.saveLearningGoal(original);
  });
  tearDown(() => h.tearDown());

  LearningGoal stored() => SettingsService(h.database).loadLearningGoal()!;

  Future<void> open(WidgetTester tester, {bool progress = false}) async {
    await h.mount(
      tester,
      Scaffold(
        body: PracticePage(
          section: progress
              ? PracticeHubSection.progress
              : PracticeHubSection.home,
        ),
      ),
    );
    final entry = progress
        ? find.widgetWithText(
            TextButton,
            i18n.t('practice.learning.edit_goal_action'),
          )
        : find.byKey(const ValueKey('practice-goal-entry'));
    await h.drive(tester, () async {
      await tester.scrollUntilVisible(
        entry,
        250,
        scrollable: find.byType(Scrollable).first,
      );
    });
    await h.tap(tester, entry);
    expect(find.byType(LearningGoalSetupSheet), findsOneWidget);
  }

  Future<void> advance(WidgetTester tester, int step) => h.tap(
    tester,
    find.widgetWithText(
      FilledButton,
      i18n.t(
        step == 2
            ? 'practice.learning.wizard_save'
            : 'practice.learning.wizard_next',
      ),
    ),
  );

  void expectUnchanged() {
    expect(stored().toMap(), original.toMap());
    expect(h.state.learningGoal!.toMap(), original.toMap());
    expect(
      h.sql.select('SELECT COUNT(*) AS n FROM word_memory_events').single['n'],
      0,
    );
  }

  for (final progress in [false, true]) {
    for (var step = 0; step < steps.length; step++) {
      final field = steps[step];
      testWidgets(
        'goal ${field.name} rejects invalid drafts and saves exact boundary '
        'progress=$progress',
        (tester) async {
          await open(tester, progress: progress);
          for (var i = 0; i < step; i++) {
            await advance(tester, i);
          }
          final invalid = [
            '',
            'abc',
            '1.5',
            '0x20',
            '-1',
            '${field.min - 1}',
            '${field.max + 1}',
            '99999999999999999999',
          ];
          for (final draft in invalid) {
            await tester.enterText(find.byType(TextField), draft);
            await advance(tester, step);
            expect(
              find.text(i18n.t('practice.learning.wizard_step_${field.name}')),
              findsOneWidget,
              reason: 'Must remain on ${field.name} for "$draft"',
            );
            expectUnchanged();
            expect(
              tester.widget<TextField>(find.byType(TextField)).controller!.text,
              draft,
            );
            expect(
              find.text(
                i18n.t(
                  'practice.learning.wizard_integer_range_error',
                  params: {'min': field.min, 'max': field.max},
                ),
              ),
              findsOneWidget,
            );
            if (step == 2) {
              expect(find.textContaining('about 20 new words'), findsNothing);
            }
          }
          final accepted = progress ? field.min : field.max;
          await tester.enterText(find.byType(TextField), '$accepted');
          final before = DateTime.now();
          for (var i = step; i < steps.length; i++) {
            await advance(tester, i);
          }
          final saved = stored();
          expect(find.byType(LearningGoalSetupSheet), findsNothing);
          expect(saved.targetWordCount, step == 0 ? accepted : 600);
          expect(saved.dailyNewQuota, step == 2 ? accepted : 20);
          if (step == 1) {
            expect(
              saved.deadline.isBefore(before.add(Duration(days: accepted))),
              isFalse,
            );
            expect(
              saved.deadline.isAfter(
                DateTime.now().add(Duration(days: accepted)),
              ),
              isFalse,
            );
          } else {
            expect(saved.deadline, original.deadline);
          }
          expect(saved.createdAt, original.createdAt);
          expect(saved.dailyReviewLimit, original.dailyReviewLimit);
          expect(saved.scopeWordbookId, original.scopeWordbookId);
          expect(h.state.learningGoal!.toMap(), saved.toMap());
          expect(
            h.state.learningTodayPlan()!.fresh.length,
            step == 2 && progress ? 1 : 2,
          );
          expect(tester.takeException(), isNull);
          await h.disposeUi(tester);
        },
      );
    }
  }

  testWidgets('quota summary follows valid edits and back navigation', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), '800');
    await advance(tester, 0);
    await advance(tester, 1);
    final days = original.remainingDays(DateTime.now());
    for (final quota in [35, 1]) {
      await tester.enterText(find.byType(TextField), '$quota');
      await tester.pump();
      expect(
        find.text(
          i18n.t(
            'practice.learning.wizard_summary',
            params: {'target': 800, 'days': days, 'quota': quota},
          ),
        ),
        findsOneWidget,
      );
    }
    await h.tap(tester, find.widgetWithText(OutlinedButton, 'Back'));
    await advance(tester, 1);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '1',
    );
    await advance(tester, 2);
    expect(stored().dailyNewQuota, 1);
    expect(stored().targetWordCount, 800);
    expect(stored().deadline, original.deadline);
    expect(h.state.learningTodayPlan()!.fresh.length, 1);
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });

  testWidgets('invalid quota can go back or cancel without persisting drafts', (
    tester,
  ) async {
    await open(tester, progress: true);
    await advance(tester, 0);
    await advance(tester, 1);
    await tester.enterText(find.byType(TextField), '501');
    await advance(tester, 2);
    expect(find.byType(LearningGoalSetupSheet), findsOneWidget);
    await h.tap(tester, find.widgetWithText(OutlinedButton, 'Back'));
    await advance(tester, 1);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '501',
    );
    await advance(tester, 2);
    expectUnchanged();
    await h.tap(tester, find.widgetWithText(TextButton, 'Cancel'));
    expect(find.byType(LearningGoalSetupSheet), findsNothing);
    expectUnchanged();
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });

  testWidgets('new goal stays absent until all three inputs are valid', (
    tester,
  ) async {
    h.state.clearLearningGoal();
    await open(tester);
    for (var step = 0; step < steps.length; step++) {
      await tester.enterText(find.byType(TextField), '');
      await advance(tester, step);
      expect(find.byType(LearningGoalSetupSheet), findsOneWidget);
      expect(SettingsService(h.database).loadLearningGoal(), isNull);
      expect(h.state.learningGoal, isNull);
      await tester.enterText(find.byType(TextField), step == 0 ? '27' : '1');
      await advance(tester, step);
    }
    expect(find.byType(LearningGoalSetupSheet), findsNothing);
    final saved = stored();
    expect(saved.targetWordCount, 27);
    expect(saved.dailyNewQuota, 1);
    expect(saved.isValid, isTrue);
    expect(saved.dailyReviewLimit, 100);
    expect(saved.scopeWordbookId, isNull);
    expect(saved.deadline.difference(saved.createdAt), const Duration(days: 1));
    expect(h.state.learningTodayPlan()!.fresh.length, 1);
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });
}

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

  Future<void> open(
    WidgetTester tester, {
    bool progress = false,
    bool mountPage = true,
  }) async {
    if (mountPage) {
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
    }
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

  Future<void> next(WidgetTester tester) => h.tap(
    tester,
    find.widgetWithText(FilledButton, i18n.t('practice.learning.wizard_next')),
  );

  Future<void> save(WidgetTester tester) => h.tap(
    tester,
    find.widgetWithText(FilledButton, i18n.t('practice.learning.wizard_save')),
  );

  Future<void> back(WidgetTester tester) => h.tap(
    tester,
    find.widgetWithText(
      OutlinedButton,
      i18n.t('practice.learning.wizard_back'),
    ),
  );

  LearningGoal stored() => SettingsService(h.database).loadLearningGoal()!;

  void expectMetadata(LearningGoal saved) {
    expect(saved.createdAt, original.createdAt);
    expect(saved.dailyReviewLimit, original.dailyReviewLimit);
    expect(saved.scopeWordbookId, original.scopeWordbookId);
    expect(h.state.learningGoal!.deadline, saved.deadline);
  }

  for (final progress in [false, true]) {
    testWidgets('goal edit progress=$progress preserves persisted deadline', (
      tester,
    ) async {
      await open(tester, progress: progress);
      if (progress) await tester.enterText(find.byType(TextField), '800');
      await next(tester);
      await next(tester);
      if (!progress) await tester.enterText(find.byType(TextField), '35');
      await save(tester);
      expect(find.byType(LearningGoalSetupSheet), findsNothing);
      final saved = stored();
      expect(saved.deadline, original.deadline);
      expect(saved.targetWordCount, progress ? 800 : original.targetWordCount);
      expect(saved.dailyNewQuota, progress ? original.dailyNewQuota : 35);
      expectMetadata(saved);
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    });
  }

  testWidgets(
    'repeated edits and reverted deadline keep the original instant',
    (tester) async {
      await open(tester);
      await next(tester);
      final displayed = tester
          .widget<TextField>(find.byType(TextField))
          .controller!
          .text;
      expect(int.parse(displayed), original.remainingDays(DateTime.now()));
      await tester.enterText(find.byType(TextField), '3');
      await next(tester);
      await back(tester);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '3',
      );
      await tester.enterText(find.byType(TextField), displayed);
      await next(tester);
      await save(tester);
      expect(stored().deadline, original.deadline);
      await open(tester, mountPage: false);
      await next(tester);
      await next(tester);
      await save(tester);
      expect(stored().deadline, original.deadline);
      expectMetadata(stored());
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'explicitly changed days create the requested persisted deadline',
    (tester) async {
      await open(tester);
      await next(tester);
      await tester.enterText(find.byType(TextField), '7');
      await next(tester);
      final before = DateTime.now();
      await save(tester);
      final after = DateTime.now();
      final saved = stored();
      expect(
        saved.deadline.isBefore(before.add(const Duration(days: 7))),
        isFalse,
      );
      expect(
        saved.deadline.isAfter(after.add(const Duration(days: 7))),
        isFalse,
      );
      expect(saved.deadline, isNot(original.deadline));
      expectMetadata(saved);
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets('back and cancel leave all persisted goal fields untouched', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), '1000');
    await next(tester);
    await tester.enterText(find.byType(TextField), '3');
    await next(tester);
    await tester.enterText(find.byType(TextField), '50');
    await back(tester);
    await h.tap(
      tester,
      find.widgetWithText(
        TextButton,
        i18n.t('practice.learning.wizard_cancel'),
      ),
    );
    expect(stored().toMap(), original.toMap());
    expect(h.state.learningGoal!.toMap(), original.toMap());
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });

  testWidgets(
    'expired goal renews for the displayed day without losing scope',
    (tester) async {
      final now = DateTime.now();
      original = LearningGoal(
        targetWordCount: original.targetWordCount,
        deadline: now.subtract(const Duration(days: 2)),
        createdAt: now.subtract(const Duration(days: 30)),
        dailyNewQuota: original.dailyNewQuota,
        dailyReviewLimit: original.dailyReviewLimit,
        scopeWordbookId: original.scopeWordbookId,
      );
      h.state.saveLearningGoal(original);
      await open(tester);
      await next(tester);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '1',
      );
      await next(tester);
      final before = DateTime.now();
      await save(tester);
      final after = DateTime.now();
      final saved = stored();
      expect(
        saved.deadline.isBefore(before.add(const Duration(days: 1))),
        isFalse,
      );
      expect(
        saved.deadline.isAfter(after.add(const Duration(days: 1))),
        isFalse,
      );
      expectMetadata(saved);
      expect(saved.isValid, isTrue);
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets('new goal keeps its default duration and saves to SQLite', (
    tester,
  ) async {
    h.state.clearLearningGoal();
    await open(tester);
    await next(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '30',
    );
    await next(tester);
    final before = DateTime.now();
    await save(tester);
    final after = DateTime.now();
    final saved = stored();
    expect(saved.createdAt.isBefore(before), isFalse);
    expect(saved.createdAt.isAfter(after), isFalse);
    expect(
      saved.deadline.difference(saved.createdAt),
      const Duration(days: 30),
    );
    expect(saved.targetWordCount, 600);
    expect(saved.dailyNewQuota, 20);
    expect(saved.dailyReviewLimit, 100);
    expect(saved.scopeWordbookId, isNull);
    expect(saved.isValid, isTrue);
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });
}

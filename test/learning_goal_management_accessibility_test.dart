import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_learning_goal_card.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_page.dart';

import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PracticeRecoveryHarness();
    await h.setUp();
    await h.state.init();
    await h.state.selectWordbook(
      h.state.wordbooks.firstWhere((b) => b.id == h.words.first.wordbookId),
    );
    final now = DateTime.now();
    h.state.saveLearningGoal(
      LearningGoal(
        targetWordCount: 10,
        createdAt: now,
        deadline: now.add(const Duration(days: 30)),
      ),
    );
  });
  tearDown(() => h.tearDown());

  for (final locale in AppI18n.supportedLanguages) {
    for (final landscape in [false, true]) {
      testWidgets(
        'scoped goal and removal fit $locale landscape=$landscape with 2x text',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = landscape
              ? const Size(800, 375)
              : const Size(375, 800);
          tester.view.viewInsets = const FakeViewPadding(bottom: 180);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetViewInsets);
          h.state.setUiLanguage(locale);
          final i18n = AppI18n(locale);
          final original = h.state.learningGoal;
          await h.mount(
            tester,
            const Scaffold(
              body: PracticePage(section: PracticeHubSection.progress),
            ),
            textScale: 2,
          );
          final clear = find.byKey(const ValueKey('practice-clear-goal'));
          await h.drive(tester, () async {
            await tester.scrollUntilVisible(
              clear,
              250,
              scrollable: find.byType(Scrollable).first,
            );
          });
          expect(find.byType(PracticeLearningGoalCard), findsOneWidget);
          expect(tester.getSize(clear).height, greaterThanOrEqualTo(48));
          expect(tester.takeException(), isNull);
          await h.tap(tester, clear);
          final confirm = find.byKey(
            const ValueKey('practice-confirm-clear-goal'),
          );
          await h.drive(tester, () => tester.ensureVisible(confirm));
          expect(
            find.text(i18n.t('practice.learning.clear_goal_message')),
            findsOneWidget,
          );
          expect(tester.getSize(confirm).height, greaterThanOrEqualTo(48));
          expect(
            tester.getCenter(confirm).dy,
            lessThan(tester.view.physicalSize.height - 180),
          );
          expect(tester.takeException(), isNull);
          await h.tap(
            tester,
            find.widgetWithText(TextButton, i18n.t('cancel')),
          );
          expect(identical(h.state.learningGoal, original), isTrue);
          await h.tap(tester, clear);
          await h.tap(tester, confirm);
          expect(h.state.learningGoal, isNull);
          expect(tester.takeException(), isNull);
          await h.disposeUi(tester);
        },
      );
    }
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/learning_goal_setup_sheet.dart';

void main() {
  for (final locale in AppI18n.supportedLanguages) {
    for (final landscape in [false, true]) {
      testWidgets('goal errors and correction fit $locale landscape=$landscape '
          'with keyboard and doubled text', (tester) async {
        final size = landscape ? const Size(800, 375) : const Size(375, 800);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final i18n = AppI18n(locale);
        LearningGoal? saved;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2),
                viewInsets: const EdgeInsets.only(bottom: 180),
              ),
              child: child!,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    saved = await showModalBottomSheet<LearningGoal>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => LearningGoalSetupSheet(i18n: i18n),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        Future<void> tapAction(Finder action) async {
          // Scroll the footer above the keyboard, including its inset padding.
          await tester.drag(
            find.byType(SingleChildScrollView),
            const Offset(0, -1200),
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(action);
          expect(tester.getCenter(action).dy, lessThan(size.height - 180));
          expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
          await tester.tap(action);
          await tester.pumpAndSettle();
        }

        final ranges = [(10, 100000), (1, 3650), (1, 500)];
        for (var step = 0; step < ranges.length; step++) {
          final field = find.byType(TextField);
          await tester.ensureVisible(field);
          await tester.enterText(field, '');
          final action = find.widgetWithText(
            FilledButton,
            i18n.t(
              step == 2
                  ? 'practice.learning.wizard_save'
                  : 'practice.learning.wizard_next',
            ),
          );
          await tapAction(action);
          expect(saved, isNull);
          expect(
            find.text(
              i18n.t(
                'practice.learning.wizard_integer_range_error',
                params: {'min': ranges[step].$1, 'max': ranges[step].$2},
              ),
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          await tester.ensureVisible(field);
          await tester.enterText(field, '${ranges[step].$1}');
          await tapAction(action);
        }
        expect(find.byType(LearningGoalSetupSheet), findsNothing);
        expect(saved!.targetWordCount, 10);
        expect(saved!.dailyNewQuota, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
}

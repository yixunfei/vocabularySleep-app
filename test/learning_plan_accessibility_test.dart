import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/learning_goal.dart';
import 'package:vocabulary_sleep_app/src/models/wordbook.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_progress_service.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/learning_goal_setup_sheet.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_learning_forecast_card.dart';

void main() {
  for (final locale in AppI18n.supportedLanguages) {
    for (final landscape in [false, true]) {
      testWidgets(
        'plan settings and forecast fit $locale landscape=$landscape',
        (tester) async {
          final size = landscape ? const Size(800, 375) : const Size(375, 800);
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.view.viewInsets = const FakeViewPadding(bottom: 180);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetViewInsets);
          final i18n = AppI18n(locale);
          LearningGoal? saved;
          Widget shell(Widget child) => MaterialApp(
            builder: (context, body) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: body!,
            ),
            home: child,
          );
          await tester.pumpWidget(
            shell(
              Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    child: const Text('Open'),
                    onPressed: () async {
                      saved = await showModalBottomSheet<LearningGoal>(
                        context: context,
                        isScrollControlled: true,
                        builder: (_) => LearningGoalSetupSheet(
                          i18n: i18n,
                          currentWordbookId: 1,
                          currentBookLanes: const LaneDistribution(
                            newCount: 600,
                          ),
                          wordbooks: const [
                            Wordbook(
                              id: 1,
                              name: 'A long wordbook name for planning',
                              path: 'custom:layout',
                              wordCount: 600,
                              createdAt: null,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          );
          Future<void> tap(Finder action) async {
            await tester.ensureVisible(action);
            await tester.pumpAndSettle();
            await tester.tap(action);
            await tester.pumpAndSettle();
          }

          await tap(find.text('Open'));
          final next = find.widgetWithText(
            FilledButton,
            i18n.t('practice.learning.wizard_next'),
          );
          await tap(next);
          await tap(next);
          await tester.enterText(find.byType(TextField), '1');
          final options = find.byKey(const ValueKey('goal-plan-options'));
          await tap(options);
          final review = find.byKey(const ValueKey('goal-review-limit'));
          await tester.enterText(review, 'abc');
          await tap(options);
          final save = find.widgetWithText(
            FilledButton,
            i18n.t('practice.learning.wizard_save'),
          );
          await tap(save);
          expect(saved, isNull);
          expect(review, findsOneWidget);
          expect(
            find.text(
              i18n.t(
                'practice.learning.wizard_integer_range_error',
                params: {'min': 0, 'max': 100000},
              ),
            ),
            findsOneWidget,
          );
          await tester.enterText(review, '0');
          await tap(find.byKey(const ValueKey('goal-new-words-enabled')));
          await tap(find.byType(DropdownButtonFormField<int>));
          await tap(find.text('A long wordbook name for planning').last);
          final selectedText = find.descendant(
            of: find.byType(DropdownButtonFormField<int>),
            matching: find.text('A long wordbook name for planning'),
          );
          final paragraph = tester.renderObject<RenderParagraph>(selectedText);
          expect(
            paragraph.size.height,
            greaterThanOrEqualTo(
              paragraph.getMinIntrinsicHeight(paragraph.size.width) - 0.1,
            ),
            reason: 'The selected scope must paint complete text lines.',
          );
          final adopt = find.byKey(const ValueKey('goal-adopt-quota'));
          expect(tester.getSize(adopt).height, greaterThanOrEqualTo(48));
          await tap(adopt);
          await tester.drag(
            find.byType(SingleChildScrollView),
            const Offset(0, -3000),
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(save);
          expect(tester.getCenter(save).dy, lessThan(size.height - 180));
          await tap(save);
          expect(saved!.dailyReviewLimit, 0);
          expect(saved!.scopeWordbookId, 1);
          expect(saved!.dailyNewQuota, 20);
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(
            shell(
              Scaffold(
                body: SingleChildScrollView(
                  child: PracticeLearningForecastCard(
                    i18n: i18n,
                    scopeDescription: 'A long wordbook name for planning',
                    report: LearningProgressReport(
                      generatedAt: DateTime(2026, 12, 30),
                      currentStreakDays: 0,
                      laneDistribution: const LaneDistribution(),
                      dueToday: 10,
                      dueNext7Days: const [10, 0, 1000, 2, 3, 4, 5],
                      reviewedToday: 0,
                      masteredTowardGoal: 0,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tap(find.text(i18n.t('practice.learning.forecast_title')));
          await tester.ensureVisible(
            find.byKey(const ValueKey('learning-forecast-day-6')),
          );
          expect(
            find.byKey(const ValueKey('learning-forecast-day-6')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}

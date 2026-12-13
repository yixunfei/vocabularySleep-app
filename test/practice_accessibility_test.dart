import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  setUp(() async {
    h = PracticeRecoveryHarness();
    await h.setUp();
    await h.loadPreviewFont();
  });
  tearDown(() async {
    await h.tearDown();
    debugDefaultTargetPlatformOverride = null;
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    for (final size in [const Size(375, 812), const Size(812, 375)]) {
      for (final locale in ['zh', 'en', 'ja', 'de', 'fr', 'es', 'ru']) {
        testWidgets('${platform.name} $size $locale 2x feedback and result', (
          tester,
        ) async {
          debugDefaultTargetPlatformOverride = platform;
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final semantics = tester.ensureSemantics();
          try {
            h.state.setUiLanguage(locale);
            h.state.updatePracticeSessionPreferences(
              showAnswerFeedbackDialog: true,
            );
            final i18n = AppI18n(locale);
            await h.mount(
              tester,
              PracticeSessionPage(
                title: 'Accessibility',
                words: [h.words.first],
              ),
              textScale: 2,
            );
            expect(tester.takeException(), isNull);
            final missed = find.widgetWithText(
              OutlinedButton,
              i18n.t('inline.ui.pages.practice_session_page.not_yet_b8d1a5'),
            );
            await tester.scrollUntilVisible(
              missed,
              150,
              scrollable: find.byType(Scrollable).first,
            );
            await h.tap(tester, missed);
            expect(tester.takeException(), isNull);
            final quality = find.byKey(
              const ValueKey('practice-quality-again'),
            );
            if (platform == TargetPlatform.windows) {
              await tester.scrollUntilVisible(
                quality,
                150,
                scrollable: find.byType(Scrollable).first,
              );
            }
            await tester.ensureVisible(quality);
            await tester.pumpAndSettle();
            expect(
              tester.getSemantics(quality),
              isSemantics(
                isButton: true,
                hasEnabledState: true,
                isEnabled: true,
                hasSelectedState: true,
                isSelected: true,
                isFocusable: true,
                hasTapAction: true,
                label: i18n.t('practice.feedback.again'),
              ),
            );
            final finish = find.widgetWithText(
              FilledButton,
              i18n.t(
                'inline.ui.pages.practice_session_page.finish_round_231443',
              ),
            );
            await tester.ensureVisible(finish);
            await tester.pumpAndSettle();
            expect(tester.getSize(finish).height, greaterThanOrEqualTo(48));
            if ((locale == 'de' &&
                    platform == TargetPlatform.android &&
                    size.width > size.height) ||
                (locale == 'en' &&
                    platform == TargetPlatform.windows &&
                    size.width < size.height)) {
              await tester.runAsync(() async {
                final boundary = tester.renderObject<RenderRepaintBoundary>(
                  find.byKey(const ValueKey('practice-recovery-capture')),
                );
                final capture = await boundary.toImage();
                final bytes = await capture.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                await File(
                  'build/learning-501-${platform.name}-$locale.png',
                ).writeAsBytes(bytes!.buffer.asUint8List());
                capture.dispose();
              });
            }
            await h.tap(tester, finish);
            expect(tester.takeException(), isNull);
            expect(
              h.sql.select('SELECT * FROM practice_answer_receipts'),
              hasLength(1),
            );
            expect(
              find.byKey(const ValueKey('practice-session-result')),
              findsOneWidget,
            );
            await h.disposeUi(tester);
          } finally {
            semantics.dispose();
            debugDefaultTargetPlatformOverride = null;
          }
        });
      }
    }
    testWidgets(
      '${platform.name} Tab and Enter complete feedback without pointer',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          h.state.updatePracticeSessionPreferences(
            showAnswerFeedbackDialog: true,
          );
          await h.mount(
            tester,
            PracticeSessionPage(title: 'Keyboard', words: [h.words.first]),
          );
          final answer = find.widgetWithText(FilledButton, 'Remembered');
          await tabTo(tester, answer);
          expect(tester.getSize(answer).height, greaterThanOrEqualTo(48));
          await h.drive(
            tester,
            () => tester.sendKeyEvent(LogicalKeyboardKey.enter),
          );
          expect(
            h.sql.select('SELECT * FROM practice_answer_receipts'),
            isEmpty,
          );
          await tabTo(
            tester,
            find.widgetWithText(FilledButton, 'Finish round'),
          );
          await h.drive(
            tester,
            () => tester.sendKeyEvent(LogicalKeyboardKey.enter),
          );
          expect(
            h.sql.select('SELECT * FROM practice_answer_receipts'),
            hasLength(1),
          );
          expect(
            find.byKey(const ValueKey('practice-session-result')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          await h.disposeUi(tester);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
    testWidgets(
      '${platform.name} flashcard recall restores focus and preserves the self-rating',
      (tester) async {
        tester.view.physicalSize = const Size(375, 667);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        h.state.updatePracticeSessionPreferences(
          showAnswerFeedbackDialog: true,
        );
        final word = h.words.first;
        await h.mount(
          tester,
          PracticeSessionPage(title: 'Flashcard recall', words: [word]),
          textScale: 1.4,
        );
        final recall = find.widgetWithText(TextButton, 'Restate the meaning');
        expect(recall, findsNothing);
        await h.tap(tester, find.text('Reveal answer'));
        expect(recall, findsOneWidget);
        await tabTo(tester, recall);
        final beforeRating = FocusManager.instance.primaryFocus;
        await h.drive(
          tester,
          () => tester.sendKeyEvent(LogicalKeyboardKey.enter),
        );
        expect(find.text(word.word, findRichText: true), findsOneWidget);
        expect(
          find.text(word.displayMeaning, findRichText: true),
          findsNothing,
        );
        await h.tap(tester, find.widgetWithText(TextButton, 'Reveal answer'));
        expect(
          find.text(word.displayMeaning, findRichText: true),
          findsOneWidget,
        );
        await h.drive(tester, tester.binding.handlePopRoute);
        expect(FocusManager.instance.primaryFocus, same(beforeRating));
        expect(h.sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);

        await h.tap(tester, find.widgetWithText(OutlinedButton, 'Not yet'));
        final feedback = platform == TargetPlatform.android
            ? find.byType(AlertDialog)
            : find.byKey(const ValueKey('practice-answer-feedback-card'));
        Finder inFeedback(Finder finder) =>
            find.descendant(of: feedback, matching: finder);
        final reason = inFeedback(find.widgetWithText(FilterChip, 'Meaning'));
        await h.tap(tester, reason);
        await h.tap(tester, inFeedback(find.text('Answer coaching')));
        final restateAfterRating = inFeedback(recall);
        await tabTo(tester, restateAfterRating);
        final duringRating = FocusManager.instance.primaryFocus;
        await h.drive(
          tester,
          () => tester.sendKeyEvent(LogicalKeyboardKey.enter),
        );
        expect(
          find.text(word.displayMeaning, findRichText: true),
          findsNothing,
        );
        await h.drive(tester, tester.binding.handlePopRoute);
        expect(FocusManager.instance.primaryFocus, same(duringRating));
        expect(tester.widget<FilterChip>(reason).selected, isTrue);
        final again = inFeedback(
          find.byKey(const ValueKey('practice-quality-again')),
        );
        expect(tester.widget<ChoiceChip>(again).selected, isTrue);
        expect(h.sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
        expect(h.sql.select('SELECT * FROM word_memory_events'), isEmpty);
        await h.tap(tester, find.widgetWithText(FilledButton, 'Finish round'));
        final receipt = h.sql
            .select('SELECT payload FROM practice_answer_receipts')
            .single;
        final submitted = jsonDecode(receipt['payload'] as String) as Map;
        expect(submitted['objectiveCorrect'], isNull);
        expect(submitted['quality'], AnswerQuality.again.toSm2Quality());
        expect(submitted['weakReasonIds'], contains('meaning'));
        expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(1));
        expect(tester.takeException(), isNull);
        await h.disposeUi(tester);
      },
      variant: TargetPlatformVariant({platform}),
    );
  }
}

Future<void> tabTo(WidgetTester tester, Finder target) async {
  for (var step = 0; step < 60; step++) {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null &&
        (target.evaluate().contains(focused) ||
            find
                .ancestor(
                  of: find.byElementPredicate((e) => identical(e, focused)),
                  matching: target,
                )
                .evaluate()
                .isNotEmpty)) {
      return;
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
  }
  fail('Tab traversal did not reach $target');
}

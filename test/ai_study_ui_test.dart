import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_study_controller.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_settings_page.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_study_page.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_study_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_detail_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'test_support/practice_recovery_harness.dart';
import 'test_support/ai_study_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  setUpAll(() async {
    await AppI18nCatalog.loadFromAssets();
  });
  setUp(() async {
    h = PracticeRecoveryHarness();
    await h.setUp();
  });
  tearDown(() async {
    await h.tearDown();
  });

  Future<void> mount(
    WidgetTester tester,
    Widget page,
    AiStudyController controller, {
    String language = 'en',
    double scale = 1,
  }) async {
    h.state.setUiLanguage(language);
    await h.drive(
      tester,
      () => tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith((_) => h.state),
            aiStudyProvider.overrideWithValue(controller),
          ],
          child: MaterialApp(
            theme: h.previewTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: RepaintBoundary(
                key: const ValueKey('ai-preview'),
                child: child!,
              ),
            ),
            home: page,
          ),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        250,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  for (final language in AppI18n.supportedLanguages) {
    testWidgets(
      'local study and settings fit narrow screen with large text: $language',
      (tester) async {
        tester.view.physicalSize = const Size(375, 667);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final ai = AiStudyHarness();
        await mount(
          tester,
          const AiStudyPage(word: 'alpha', meaning: 'first'),
          ai.controller,
          language: language,
          scale: 2,
        );
        final i18n = AppI18n(language);
        await tap(tester, find.byKey(const ValueKey('ai-generate')));
        expect(
          find.text(
            i18n.t(
              'ai.local.explain',
              params: {'word': 'alpha', 'meaning': 'first'},
            ),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tap(tester, find.byTooltip(i18n.t('ai.settings.title')));
        expect(find.text(i18n.t('ai.settings.privacy')), findsOneWidget);
        await tap(tester, find.text(i18n.t('ai.settings.save')));
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('ai-settings-message')),
          -80,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        expect(find.text(i18n.t('ai.settings.saved')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await h.disposeUi(tester);
        ai.controller.dispose();
      },
    );
  }

  testWidgets(
    'settings opt in saves secret, opens online help and returns without exposing key',
    (tester) async {
      final ai = AiStudyHarness();
      await mount(tester, const AiSettingsPage(), ai.controller);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      final keyField = find.byType(TextField).at(2);
      await tester.ensureVisible(keyField);
      await tester.enterText(keyField, 'widget-secret');
      await tap(tester, find.text('Save settings'));
      expect(ai.controller.isEnabled, isTrue);
      expect(ai.secrets.value, 'widget-secret');
      expect((tester.widget<TextField>(keyField)).controller!.text, isEmpty);
      expect(jsonEncode(ai.store.values), isNot(contains('widget-secret')));
      await h.disposeUi(tester);
      ai.controller.dispose();
    },
  );

  testWidgets('storage failure is visible and does not enable online mode', (
    tester,
  ) async {
    final ai = AiStudyHarness();
    ai.secrets.fail = true;
    await mount(tester, const AiSettingsPage(), ai.controller);
    final keyField = find.byType(TextField).at(2);
    await tester.ensureVisible(keyField);
    await tester.enterText(keyField, 'unused');
    await tap(tester, find.text('Save settings'));
    expect(
      find.text(AppI18n('en').t('ai.settings.storage_error')),
      findsOneWidget,
    );
    expect(ai.controller.isEnabled, isFalse);
    await h.disposeUi(tester);
    ai.controller.dispose();
  });

  testWidgets(
    'word detail opens exact context and settings are available from the assistant',
    (tester) async {
      final ai = AiStudyHarness();
      await mount(
        tester,
        WordDetailPage(initialWord: h.words.first, lockToInitialEntry: true),
        ai.controller,
      );
      await tap(tester, find.byTooltip('AI study assistant'));
      expect(find.byType(AiStudyPage), findsOneWidget);
      expect(find.text('alpha'), findsOneWidget);
      expect(find.text('beta'), findsNothing);
      await tap(tester, find.byTooltip('AI settings'));
      expect(find.byType(AiSettingsPage), findsOneWidget);
      await h.disposeUi(tester);
      ai.controller.dispose();
    },
  );

  testWidgets(
    'feedback AI leaves answers unchanged then result AI receives aggregate only',
    (tester) async {
      final ai = AiStudyHarness();
      h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: true);
      await mount(
        tester,
        PracticeSessionPage(title: 'AI test', words: [h.words.first]),
        ai.controller,
      );
      await h.tap(tester, find.widgetWithText(FilledButton, 'Remembered'));
      await tap(
        tester,
        find.widgetWithText(OutlinedButton, 'AI study assistant'),
      );
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
      await tap(tester, find.byKey(const ValueKey('ai-generate')));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await h.tap(tester, find.widgetWithText(FilledButton, 'Finish round'));
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      await tap(
        tester,
        find.widgetWithText(OutlinedButton, 'AI study assistant'),
      );
      expect(
        find.text('1 answers, 1 remembered, 0 to reinforce'),
        findsOneWidget,
      );
      expect(find.text('alpha'), findsNothing);
      await h.disposeUi(tester);
      ai.controller.dispose();
    },
  );

  testWidgets('cancel and navigate away discard late online output', (
    tester,
  ) async {
    final gate = Completer<http.Response>();
    final ai = AiStudyHarness(
      clientFactory: () => MockClient((_) => gate.future),
    );
    await ai.enable();
    await mount(
      tester,
      const AiStudyPage(word: 'alpha', meaning: 'first'),
      ai.controller,
    );
    await tester.ensureVisible(find.byKey(const ValueKey('ai-generate')));
    await tester.tap(find.byKey(const ValueKey('ai-generate')));
    await tester.pump();
    await tester.pump();
    await tester.ensureVisible(find.text('Cancel'));
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    gate.complete(
      http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {'content': 'stale output'},
            },
          ],
        }),
        200,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('stale output'), findsNothing);
    await h.disposeUi(tester);
    ai.controller.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'online examples ignore hidden question drafts after switching modes',
    (tester) async {
      var body = '';
      final ai = AiStudyHarness(
        clientFactory: () => MockClient((r) async {
          body = r.body;
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': 'Fresh example.'},
                },
              ],
            }),
            200,
          );
        }),
      );
      await ai.enable();
      await mount(
        tester,
        const AiStudyPage(word: 'alpha', meaning: 'first'),
        ai.controller,
      );
      await tap(tester, find.text('Study questions'));
      await tester.enterText(find.byType(TextField), 'private unsent draft');
      await tap(tester, find.text('Examples'));
      await tap(tester, find.byKey(const ValueKey('ai-generate')));
      expect(find.text('Fresh example.'), findsOneWidget);
      expect(body, contains('alpha'));
      expect(body, isNot(contains('private unsent draft')));
      await h.disposeUi(tester);
      ai.controller.dispose();
    },
  );

  testWidgets('study UI preview and question validation', (tester) async {
    final ai = AiStudyHarness();
    if (Platform.environment['AI_STUDY_CAPTURE'] == '1') {
      await tester.runAsync(h.loadPreviewFont);
    }
    await mount(tester, const AiStudyPage(), ai.controller);
    await tap(tester, find.byKey(const ValueKey('ai-generate')));
    expect(find.text('Enter a study question first.'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField),
      'How can I remember new words?',
    );
    await tap(tester, find.byKey(const ValueKey('ai-generate')));
    expect(find.text(AppI18n('en').t('ai.local.chat')), findsOneWidget);
    if (Platform.environment['AI_STUDY_CAPTURE'] == '1') {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('ai-preview')),
      );
      await tester.runAsync(() async {
        final png = await (await boundary.toImage()).toByteData(
          format: ui.ImageByteFormat.png,
        );
        await File(
          'build/ai-study-503/study-preview.png',
        ).writeAsBytes(png!.buffer.asUint8List());
      });
    }
    await h.disposeUi(tester);
    ai.controller.dispose();
  });
}

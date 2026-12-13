import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_study_controller.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_settings_page.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_sense_coach_page.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_study_page.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_study_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_word_picker_page.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_word_usage_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/more_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_detail_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_review_page.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/practice_answer_coach.dart';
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

  for (final reviewing in [false, true]) {
    testWidgets(
      reviewing
          ? 'sentence review discards a reply when consent is revoked at delivery'
          : 'study assistant discards a reply when consent is revoked at delivery',
      (tester) async {
        const stale = 'This result belongs to the earlier connection.';
        const sentence = 'We sat on the river bank.';
        late AiStudyHarness ai;
        Future<void>? revoked;
        var sends = 0;
        ai = AiStudyHarness(
          clientFactory: () => ClosingAiTestClient(
            (_) async {
              sends++;
              final content = reviewing
                  ? jsonEncode({
                      'version': 1,
                      'usable': true,
                      'revision': '',
                      'reason': stale,
                    })
                  : stale;
              return http.Response(
                jsonEncode({
                  'choices': [
                    {
                      'message': {'content': content},
                    },
                  ],
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            },
            () {
              revoked = ai.controller.save(
                enabled: false,
                endpoint: ai.controller.endpoint,
                model: ai.controller.model,
              );
            },
          ),
        );
        addTearDown(ai.controller.dispose);
        await tester.runAsync(ai.enable);
        await mount(
          tester,
          reviewing
              ? const AiSenseCoachPage(
                  sense: StudySenseSnapshot(
                    wordbookId: 1,
                    identity: 'bank',
                    senseIndex: 0,
                    word: 'bank',
                    meaning: 'land beside a river',
                    language: 'en',
                  ),
                  reviewing: true,
                )
              : const AiStudyPage(word: 'bank', meaning: 'land beside a river'),
          ai.controller,
        );
        if (reviewing) {
          await tester.enterText(find.byType(TextField), sentence);
          await tap(tester, find.text('Check sentence usage'));
          await h.tap(
            tester,
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Generate study help'),
            ),
          );
        } else {
          await h.tap(tester, find.byKey(const ValueKey('ai-generate')));
        }
        expect(sends, 1);
        expect(revoked, isNotNull);
        await h.drive(tester, () => revoked!);
        expect(find.text(stale, findRichText: true), findsNothing);
        expect(
          find.text(
            'The AI connection changed. Review and confirm the request again.',
          ),
          findsOneWidget,
        );
        if (reviewing) {
          expect(
            tester.widget<TextField>(find.byType(TextField)).controller!.text,
            sentence,
          );
        }
        await h.disposeUi(tester);
      },
    );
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
      expect(find.byType(AiWordUsagePage), findsOneWidget);
      expect(find.text('alpha', findRichText: true), findsOneWidget);
      expect(find.text('beta'), findsNothing);
      await tap(tester, find.text('Try recalling the word'));
      expect(find.text('alpha', findRichText: true), findsNothing);
      expect(find.text('Recall the word from its meaning.'), findsOneWidget);
      await tap(tester, find.text('Reveal answer'));
      expect(find.text('alpha', findRichText: true), findsOneWidget);
      await tap(tester, find.byTooltip('AI settings'));
      expect(find.byType(AiSettingsPage), findsOneWidget);
      await h.disposeUi(tester);
      ai.controller.dispose();
    },
  );

  testWidgets(
    'global assistant offers practice, refreshes history and sends only the typed question',
    (tester) async {
      const question = 'What is a natural way to indicate proximity?';
      const answer = 'Use “next to” for a nearby place.';
      final payloads = <Map>[];
      final ai = AiStudyHarness(
        clientFactory: () => MockClient((request) async {
          final message = (jsonDecode(request.body)['messages'] as List).last;
          payloads.add(
            jsonDecode((message['content'] as String).split('\n').last) as Map,
          );
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': answer},
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(ai.controller.dispose);
      await tester.runAsync(() async {
        FlutterSecureStorage.setMockInitialValues({});
        await h.state.init();
        await ai.enable();
      });
      await mount(tester, const Scaffold(body: MorePage()), ai.controller);
      await h.tap(
        tester,
        find.widgetWithText(OutlinedButton, 'AI study assistant'),
      );
      expect(find.byType(AiStudyPage), findsOneWidget);
      expect(h.state.practiceSessionHistory, isEmpty);
      final practice = find.widgetWithText(OutlinedButton, 'Open practice');
      await h.tap(tester, practice);
      expect(find.byType(PracticePage), findsOneWidget);

      await h.drive(
        tester,
        () => h.state.recordPracticeSession(
          title: 'Local history only',
          total: 1,
          remembered: 1,
          rememberedWords: [h.words.first.word],
          weakWords: [],
        ),
      );
      expect(h.state.practiceSessionHistoryCount, 1);
      await h.tap(
        tester,
        find.widgetWithIcon(IconButton, Icons.arrow_back).first,
      );
      expect(find.byType(AiStudyPage), findsOneWidget);
      expect(practice, findsNothing);
      await h.tap(
        tester,
        find.widgetWithText(OutlinedButton, 'Practice review'),
      );
      expect(find.byType(PracticeReviewPage), findsOneWidget);
      expect(find.text('Local history only'), findsOneWidget);
      await h.tap(tester, find.byTooltip('Back'));
      expect(payloads, isEmpty);

      final send = find.byKey(const ValueKey('ai-generate'));
      await tap(tester, send);
      expect(find.text('Enter a study question first.'), findsOneWidget);
      expect(payloads, isEmpty);
      await tester.enterText(find.byType(TextField), question);
      await tap(tester, send);
      expect(payloads, [
        {'question': question},
      ]);
      expect(find.text(answer, findRichText: true), findsOneWidget);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'global word picker returns to the scrolled page of the selected sense',
    (tester) async {
      final ai = AiStudyHarness();
      addTearDown(ai.controller.dispose);
      await tester.runAsync(() async {
        FlutterSecureStorage.setMockInitialValues({});
        await h.database.importWordbook(
          sourcePath: 'custom:assistant-picker',
          name: 'Assistant picker',
          entries: [
            for (var index = 0; index < 60; index++)
              WordEntryPayload(
                word: index == 52 ? 'bank' : 'word-$index',
                primaryGloss: index == 52
                    ? 'financial institution\nland beside a river'
                    : 'meaning $index',
                fields: const [],
              ),
          ],
        );
        await h.state.init();
        await h.state.selectWordbook(
          h.state.wordbooks.singleWhere(
            (book) => book.path == 'custom:assistant-picker',
          ),
        );
      });
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(
        tester,
        const Scaffold(body: MorePage()),
        ai.controller,
        scale: 1.4,
      );
      await tap(
        tester,
        find.widgetWithText(OutlinedButton, 'AI study assistant'),
      );
      await tap(tester, find.text('Choose a study word'));
      expect(find.byType(AiWordPickerPage), findsOneWidget);
      await tap(tester, find.text('Next page'));
      final picker = find.byType(AiWordPickerPage);
      final page = find.descendant(
        of: picker,
        matching: find.byKey(const ValueKey(30)),
      );
      final bank = find.widgetWithText(ListTile, 'bank');
      await tester.scrollUntilVisible(
        bank,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(bank);
      await tester.pumpAndSettle();
      final position = tester.getTopLeft(bank).dy;
      await h.tap(tester, bank);
      await tap(tester, find.widgetWithText(ListTile, 'land beside a river'));
      expect(
        find.text('land beside a river', findRichText: true),
        findsWidgets,
      );
      await tap(tester, find.text('Try recalling the word'));
      expect(find.text('Recall the word from its meaning.'), findsOneWidget);
      expect(find.text('bank', findRichText: true), findsNothing);
      await tap(tester, find.text('Reveal answer'));
      expect(find.text('bank', findRichText: true), findsOneWidget);
      await tap(tester, find.byTooltip('Back'));
      expect(page, findsOneWidget);
      expect(bank.hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(bank).dy, closeTo(position, 2));
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'sentence review sends only the confirmed draft for the chosen sense',
    (tester) async {
      const wrong = 'I took a seat in the bank.';
      const revision = 'I sat on the bank.';
      const pending = 'We watched the sunset from the bank.';
      const staleReason = 'Late reply from the closed page.';
      const freshReason = 'This sentence places the viewers beside the river.';
      final gate = Completer<http.Response>();
      final payloads = <Map<String, Object?>>[];
      http.Response reply(bool usable, String revision, String reason) =>
          http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': jsonEncode({
                      'version': 1,
                      'usable': usable,
                      'revision': revision,
                      'reason': reason,
                    }),
                  },
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
      final ai = AiStudyHarness(
        clientFactory: () => MockClient((request) async {
          final body = jsonDecode(request.body) as Map;
          final prompt = (body['messages'] as List).last['content'] as String;
          payloads.add((jsonDecode(prompt.split('\n').last) as Map).cast());
          return switch (payloads.length) {
            1 => reply(false, revision, 'Use “on” for the side of a river.'),
            2 => reply(true, '', 'This fits the riverbank meaning.'),
            3 => await gate.future,
            _ => reply(true, '', freshReason),
          };
        }),
      );
      addTearDown(ai.controller.dispose);
      final word = (await tester.runAsync(() async {
        await h.seed();
        await h.database.importWordbook(
          sourcePath: 'custom:sentence-review',
          name: 'Private book',
          entries: const [
            WordEntryPayload(
              word: 'bank',
              primaryGloss: 'financial institution\nland beside a river',
              fields: [],
            ),
          ],
        );
        final book = h.database.getWordbooks().singleWhere(
          (book) => book.path == 'custom:sentence-review',
        );
        await ai.enable();
        return h.database.getWords(book.id).single;
      }))!;
      final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
      final events = h.sql.select('SELECT * FROM word_memory_events');
      final wordDetail = WordDetailPage(
        initialWord: word,
        lockToInitialEntry: true,
      );
      await mount(tester, wordDetail, ai.controller);
      await tap(tester, find.byTooltip('AI study assistant'));
      await tap(tester, find.widgetWithText(ListTile, 'land beside a river'));
      final openReview = find.widgetWithText(
        TextButton,
        'Write a sentence with this meaning',
      );
      await tap(tester, openReview);

      final input = find.byType(TextField);
      final check = find.text('Check sentence usage');
      final dialog = find.byType(AlertDialog);
      await tap(tester, check);
      expect(find.text('Write a sentence first.'), findsOneWidget);
      await tester.enterText(input, 'Never send this draft.');
      await tap(tester, check);
      await tap(
        tester,
        find.descendant(of: dialog, matching: find.text('Cancel')),
      );
      expect(payloads, isEmpty);

      await tester.enterText(input, wrong);
      await tap(tester, check);
      await h.drive(
        tester,
        () => ai.controller.save(
          enabled: true,
          endpoint: ai.controller.endpoint,
          model: ai.controller.model,
          apiKey: 'rotated-sentence-key',
        ),
      );
      await tap(
        tester,
        find.widgetWithText(FilledButton, 'Generate study help'),
      );
      expect(payloads, isEmpty);
      expect(tester.widget<TextField>(input).controller!.text, wrong);
      expect(
        find.text(
          'The AI connection changed. Review and confirm the request again.',
        ),
        findsOneWidget,
      );

      Future<void> confirm(String sentence, {bool settle = true}) async {
        await tester.enterText(input, sentence);
        await tap(tester, check);
        expect(
          find.descendant(of: dialog, matching: find.text(sentence)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: dialog,
            matching: find.text('land beside a river'),
          ),
          findsOneWidget,
        );
        await h.tap(
          tester,
          find.widgetWithText(FilledButton, 'Generate study help'),
          settle: settle,
        );
      }

      await confirm(wrong);
      expect(payloads.single['sentence'], wrong);
      expect(find.text('Suggested revision'), findsOneWidget);
      expect(find.text(revision, findRichText: true), findsOneWidget);
      expect(
        find.text('Use “on” for the side of a river.', findRichText: true),
        findsOneWidget,
      );
      await confirm(revision);
      expect(find.text('The original sentence works'), findsOneWidget);
      expect(find.text('Suggested revision'), findsNothing);

      try {
        await confirm(pending, settle: false);
        await tester.pump();
        expect(payloads, [
          for (final sentence in [wrong, revision, pending])
            {
              'word': 'bank',
              'meaning': 'land beside a river',
              'learningLanguage': 'und',
              'explanationLanguage': 'en',
              'sentence': sentence,
            },
        ]);
        final route = ModalRoute.of(tester.element(input))!;
        await tester.pageBack();
        expect(route.isCurrent, isFalse);
        expect(route.animation!.status, isNot(AnimationStatus.dismissed));
        await tester.runAsync(() async {
          gate.complete(reply(true, '', staleReason));
          await Future<void>.delayed(Duration.zero);
        });
        await tester.pumpAndSettle();
        await tap(tester, openReview);
      } finally {
        if (!gate.isCompleted) gate.complete(reply(true, '', staleReason));
      }
      expect(tester.widget<TextField>(input).controller!.text, isEmpty);
      await confirm(pending);
      expect(payloads.where((p) => p['sentence'] == pending), hasLength(2));
      expect(find.text(freshReason, findRichText: true), findsOneWidget);
      expect(find.text(staleReason, findRichText: true), findsNothing);
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), receipts);
      expect(h.sql.select('SELECT * FROM word_memory_events'), events);
      await h.disposeUi(tester);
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
      await tap(tester, find.text('Answer coaching'));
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
      await tap(tester, find.byKey(const ValueKey('ai-generate')));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(AppI18n('en').t('ai.local.summary')), findsOneWidget);
      await h.disposeUi(tester);
      ai.controller.dispose();
    },
  );

  testWidgets(
    'choice coaching uses the actual answer and a pending request cannot delay the next word',
    (tester) async {
      final pending = Completer<http.Response>();
      final payloads = <Map>[];
      final ai = AiStudyHarness(
        clientFactory: () => MockClient((request) {
          final body = jsonDecode(request.body) as Map;
          final prompt = (body['messages'] as List).last['content'] as String;
          payloads.add(jsonDecode(prompt.split('\n').last) as Map);
          return pending.future;
        }),
      );
      addTearDown(ai.controller.dispose);
      final words = (await tester.runAsync(() async {
        await h.database.importWordbook(
          sourcePath: 'custom:meaning-feedback',
          name: 'Meaning feedback',
          entries: const [
            WordEntryPayload(
              word: 'bank',
              primaryGloss: 'land beside a river',
              fields: [],
            ),
            WordEntryPayload(
              word: 'lender',
              primaryGloss: 'financial institution',
              fields: [],
            ),
            WordEntryPayload(
              word: 'oar',
              primaryGloss: 'used to row a boat',
              fields: [],
            ),
          ],
        );
        final book = h.database.getWordbooks().singleWhere(
          (book) => book.path == 'custom:meaning-feedback',
        );
        await ai.enable();
        return h.database.getWords(book.id);
      }))!;
      h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: true);
      await mount(
        tester,
        PracticeSessionPage(
          title: 'Choice feedback',
          words: words,
          initialQuestionType: PracticeQuestionType.meaningChoice,
        ),
        ai.controller,
      );
      expect(find.text('Answer coaching'), findsNothing);
      await tap(tester, find.byKey(const ValueKey('practice-word-details')));
      expect(find.byType(WordDetailPage), findsOneWidget);
      expect(find.byTooltip('AI study assistant'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await h.tap(
        tester,
        find.widgetWithText(FilledButton, 'financial institution'),
      );
      await h.tap(
        tester,
        find.widgetWithText(FilledButton, 'Continue as weak'),
      );
      await tap(tester, find.text('Answer coaching'));
      expect(find.text('Your answer'), findsOneWidget);
      expect(
        find.text('financial institution', findRichText: true),
        findsWidgets,
      );
      expect(find.text('Expected answer'), findsOneWidget);
      expect(
        find.text('land beside a river', findRichText: true),
        findsWidgets,
      );
      await tap(
        tester,
        find.widgetWithText(OutlinedButton, 'AI study assistant'),
      );
      expect(payloads, isEmpty);
      try {
        await h.tap(
          tester,
          find.byKey(const ValueKey('ai-generate')),
          settle: false,
        );
        expect(payloads.single, {
          'word': 'bank',
          'meaning': 'land beside a river',
          'weakReasons': ['meaning'],
          'questionType': 'meaning_choice',
          'submitted': 'financial institution',
        });
        await tester.pageBack();
        await tester.pumpAndSettle();
        await h.tap(tester, find.widgetWithText(FilledButton, 'Next word'));
        expect(find.text('lender'), findsWidgets);
        final payload =
            h.sql
                    .select('SELECT payload FROM practice_answer_receipts')
                    .single['payload']
                as String;
        expect((jsonDecode(payload) as Map)['objectiveCorrect'], isFalse);
        expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(1));
      } finally {
        pending.complete(http.Response('late response', 200));
      }
      await h.disposeUi(tester);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'reason-only choice coaching does not display or send an invented answer',
    (tester) async {
      final prompts = <String>[];
      final ai = AiStudyHarness(
        clientFactory: () => MockClient((request) async {
          final body = jsonDecode(request.body) as Map;
          prompts.add((body['messages'] as List).last['content'] as String);
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': 'Picture a river and say where you stand.',
                  },
                },
              ],
            }),
            200,
          );
        }),
      );
      addTearDown(ai.controller.dispose);
      await tester.runAsync(ai.enable);
      await mount(
        tester,
        Scaffold(
          body: PracticeAnswerCoach(
            i18n: AppI18n('en'),
            type: PracticeQuestionType.meaningChoice,
            word: 'bank',
            meaning: 'land beside a river',
            reasonIds: const ['meaning'],
          ),
        ),
        ai.controller,
      );
      await tap(tester, find.text('Answer coaching'));
      expect(find.text('Expected answer'), findsOneWidget);
      expect(find.text('Your answer'), findsNothing);
      expect(
        find.text('Think of a situation where this meaning applies.'),
        findsOneWidget,
      );
      await tap(
        tester,
        find.widgetWithText(OutlinedButton, 'AI study assistant'),
      );
      expect(prompts, isEmpty);
      await h.tap(tester, find.byKey(const ValueKey('ai-generate')));
      final prompt = prompts.single;
      expect(
        prompt,
        contains('give a possible cue without inventing an answer'),
      );
      expect(jsonDecode(prompt.split('\n').last), {
        'word': 'bank',
        'meaning': 'land beside a river',
        'weakReasons': ['meaning'],
        'questionType': 'meaning_choice',
      });
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'correcting transposed letters in self-check preserves the original spelling result',
    (tester) async {
      final ai = AiStudyHarness();
      addTearDown(ai.controller.dispose);
      h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: true);
      await mount(
        tester,
        const PracticeSessionPage(
          title: 'Spelling feedback',
          initialQuestionType: PracticeQuestionType.spelling,
          words: [
            WordEntry(
              wordbookId: 0,
              word: 'receive',
              primaryGloss: 'get something',
            ),
          ],
        ),
        ai.controller,
      );
      final input = find.byKey(const ValueKey('practice-spelling-input'));
      await tester.enterText(input, 'recieve');
      await h.tap(tester, find.widgetWithText(FilledButton, 'Submit'));
      await h.tap(
        tester,
        find.widgetWithText(FilledButton, 'Continue as weak'),
      );
      final again = find.byKey(
        ValueKey('practice-quality-${AnswerQuality.again.storageValue}'),
      );
      final meaningReason = find.widgetWithText(FilterChip, 'Meaning');
      await tap(tester, meaningReason);
      await tap(tester, find.text('Answer coaching'));
      final submitted = find.byWidgetPredicate(
        (widget) =>
            widget is SelectableText &&
            widget.textSpan?.toPlainText() == 'recieve',
      );
      final marked = tester
          .widget<SelectableText>(submitted)
          .textSpan!
          .children!;
      expect(
        [
          for (final (index, span) in marked.indexed)
            if (span.style?.decoration == TextDecoration.underline) index,
        ],
        [3, 4],
      );
      await tap(tester, find.text('Try spelling with the answer hidden'));
      expect(find.text('receive', findRichText: true), findsNothing);
      await tester.enterText(find.byType(TextField), 'receive');
      await tap(tester, find.text('Check this spelling'));
      expect(find.text('This spelling matches.'), findsOneWidget);
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(again).selected, isTrue);
      expect(tester.widget<FilterChip>(meaningReason).selected, isTrue);
      await h.tap(tester, find.widgetWithText(FilledButton, 'Finish round'));
      final receipt =
          h.sql
                  .select('SELECT payload FROM practice_answer_receipts')
                  .single['payload']
              as String;
      final payload = jsonDecode(receipt) as Map;
      expect(payload['objectiveCorrect'], isFalse);
      expect(payload['quality'], AnswerQuality.again.toSm2Quality());
      expect(
        payload['weakReasonIds'],
        unorderedEquals(['meaning', 'spelling']),
      );
      await h.disposeUi(tester);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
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

  testWidgets('closing the global assistant prevents a late cached reply', (
    tester,
  ) async {
    const question = 'How do I remember this word?';
    final gate = Completer<http.Response>();
    var requests = 0;
    http.Response reply(String text) => http.Response(
      jsonEncode({
        'choices': [
          {
            'message': {'content': text},
          },
        ],
      }),
      200,
    );

    final ai = AiStudyHarness(
      clientFactory: () => MockClient((_) async {
        requests++;
        return requests == 1 ? await gate.future : reply('Fresh study help.');
      }),
    );
    addTearDown(ai.controller.dispose);
    await tester.runAsync(ai.enable);
    await mount(tester, const Scaffold(body: MorePage()), ai.controller);
    final entry = find.widgetWithText(OutlinedButton, 'AI study assistant');
    final send = find.byKey(const ValueKey('ai-generate'));
    final input = find.byType(TextField);

    try {
      await tap(tester, entry);
      await tester.enterText(input, question);
      await h.tap(tester, send, settle: false);
      expect(requests, 1);
      final route = ModalRoute.of(tester.element(input))!;
      await tester.pageBack();
      expect(route.isCurrent, isFalse);
      expect(route.animation!.status, isNot(AnimationStatus.dismissed));
      await tester.runAsync(() async {
        gate.complete(reply('Late study help.'));
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpAndSettle();

      await tap(tester, entry);
      await tester.enterText(input, question);
      await h.tap(tester, send);
      expect(requests, 2);
      expect(
        find.text('Fresh study help.', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('Late study help.', findRichText: true), findsNothing);
    } finally {
      if (!gate.isCompleted) gate.complete(reply('Late study help.'));
    }
    await h.disposeUi(tester);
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

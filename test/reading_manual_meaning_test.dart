import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http;
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_study_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_create_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';

import 'test_support/ai_study_harness.dart';
import 'test_support/pinned_practice_ui_harness.dart';
import 'test_support/practice_recovery_harness.dart';

const _enter = 'Enter the meaning to use in this passage';
const _firstMeaning = 'train platform';
const _editedMeaning = 'train platform beside the tracks';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppI18nCatalog.loadFromAssets);

  testWidgets(
    'a passage-only meaning survives reopen and reaches the preview',
    (tester) async {
      final h = PracticeRecoveryHarness();
      final requests = <Map<String, dynamic>>[];
      final ai = AiStudyHarness(
        clientFactory: () => http.MockClient((request) async {
          final messages = jsonDecode(request.body)['messages'] as List;
          final prompt = messages.last['content'] as String;
          requests.add(
            jsonDecode(prompt.split('\n').last) as Map<String, dynamic>,
          );
          final passage = jsonEncode({
            'version': 1,
            'title': 'Station cue ${requests.length}',
            'paragraphs': [
              {
                'spans': [
                  {'text': 'Wait on the '},
                  {'text': 'platform', 'target': 0},
                  {'text': ' beside the tracks until the train arrives.'},
                ],
              },
            ],
            'questions': [],
          });
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': passage},
                  'finish_reason': 'stop',
                },
              ],
            }),
            200,
          );
        }),
      );
      addTearDown(ai.controller.dispose);
      final original = (await tester.runAsync(() async {
        FlutterSecureStorage.setMockInitialValues({});
        await h.setUp();
        addTearDown(h.tearDown);
        await h.database.importWordbook(
          sourcePath: 'custom:passage-source',
          name: 'Private source book',
          entries: const [WordEntryPayload(word: 'platform', fields: [])],
        );
        await h.state.init();
        h.state.setUiLanguage('en');
        final book = h.state.wordbooks.singleWhere(
          (book) => book.path == 'custom:passage-source',
        );
        await h.state.selectWordbook(book);
        await h.seed();
        await ai.enable();
        return h.database.getWords(book.id).single;
      }))!;
      expect(original.displayMeaning, isEmpty);
      final originalJson = original.toJsonMap();
      final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
      final events = h.sql.select('SELECT * FROM word_memory_events');
      expect(receipts, hasLength(1));
      expect(events, hasLength(1));
      _mobile(tester);
      await h.drive(
        tester,
        () => tester.pumpWidget(
          ProviderScope(
            overrides: [
              appStateProvider.overrideWith((_) => h.state),
              aiStudyProvider.overrideWithValue(ai.controller),
            ],
            child: MaterialApp(
              theme: h.previewTheme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.4)),
                child: child!,
              ),
              home: const ReadingLibraryPage(),
            ),
          ),
        ),
      );

      final store = h.database.readingLibrary;
      Future<void> tap(Finder finder) => _tap(tester, h, finder);
      await tap(find.text('Choose a study word'));
      final tile = find.widgetWithText(ListTile, 'platform');
      await tap(tile);
      expect(find.text(_enter), findsOneWidget);
      await tap(find.widgetWithText(TextButton, 'Cancel'));
      expect(store.draft(), isNull);
      await tap(tile);
      await _writeMeaning(tester, h, '  $_firstMeaning  ');
      await tap(find.text('Next · 1 words selected'));
      var draft = ReadingDraft.decode(store.draft()!);
      expect(draft.targets.single.meaning, _firstMeaning);
      expect(draft.targets.single.identity, original.stableIdentityKey);
      expect(draft.targets.single.example, isNull);

      final generate = find.widgetWithText(
        FilledButton,
        'Generate this passage',
      );
      Future<void> makePassage(String meaning, int earlier) async {
        await tap(generate);
        final dialog = find.byType(AlertDialog);
        expect(
          find.descendant(
            of: dialog,
            matching: find.text('platform\n$meaning'),
          ),
          findsOneWidget,
        );
        expect(requests, hasLength(earlier));
        await tap(find.descendant(of: dialog, matching: generate));
        expect(requests, hasLength(earlier + 1));
        expect(requests.last['targets'], [
          {'id': 0, 'word': 'platform', 'meaning': meaning},
        ]);
        final encoded = jsonEncode(requests.last);
        expect(encoded, isNot(contains('Private source book')));
        expect(encoded, isNot(contains(original.stableIdentityKey)));
      }

      await makePassage(_firstMeaning, 0);
      final oldPreview = ReadingDraft.decode(store.draft()!).preview!.encode();
      await h.drive(tester, tester.binding.handlePopRoute);
      await tap(find.text('Continue editing the draft'));
      final menu = find.descendant(
        of: tile,
        matching: find.byWidgetPredicate((widget) => widget is PopupMenuButton),
      );
      Future<void> editMeaning() async {
        await tap(menu);
        await tap(find.text('Choose a meaning'));
        expect(find.text(_enter), findsOneWidget);
        expect(
          tester.widget<TextField>(_meaningInput()).controller!.text,
          _firstMeaning,
        );
      }

      final beforeEdit = store.draft();
      await editMeaning();
      await _writeMeaning(tester, h, '   ');
      expect(store.draft(), beforeEdit);
      await editMeaning();
      await _writeMeaning(tester, h, '  $_editedMeaning  ');
      draft = ReadingDraft.decode(store.draft()!);
      expect(draft.targets.single.meaning, _editedMeaning);
      expect(draft.targets.single.key, (
        original.wordbookId,
        original.stableIdentityKey,
        0,
      ));
      expect(draft.preview!.encode(), oldPreview);
      expect(find.text('Previous passage preview'), findsOneWidget);
      await makePassage(_editedMeaning, 1);
      await tap(find.text('Open the reader'));
      await tap(find.text('Save to my library'));
      expect(
        store.load(store.list().single.id)!.material.targets.single.meaning,
        _editedMeaning,
      );

      await tap(find.text('Target words'));
      await tap(tile);
      expect(find.text(_editedMeaning, findRichText: true), findsOneWidget);
      await tap(find.text('Mark as unfamiliar'));
      await tap(find.text('Practice marked words'));
      expect(find.text('Practice preview · 0 words'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Open practice'),
            )
            .onPressed,
        isNull,
      );
      await tap(find.widgetWithText(TextButton, 'Cancel'));
      await tap(find.text('Reading self-check'));
      final recall = find.widgetWithText(ListTile, _editedMeaning);
      await tap(recall);
      final sheet = find.byType(BottomSheet);
      Finder inRecall(String text) => find.descendant(
        of: sheet,
        matching: find.text(text, findRichText: true),
      );
      expect(
        inRecall('Wait on the … beside the tracks until the train arrives.'),
        findsOneWidget,
      );
      expect(inRecall('platform'), findsNothing);
      await tap(inRecall('Reveal answer'));
      expect(inRecall('platform'), findsOneWidget);
      await h.drive(tester, tester.binding.handlePopRoute);
      expect(
        h.database.getWords(original.wordbookId).single.toJsonMap(),
        originalJson,
      );
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), receipts);
      expect(h.sql.select('SELECT * FROM word_memory_events'), events);
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'a frozen blank gloss keeps its position but cannot start practice',
    (tester) async {
      final h = PinnedPracticeUiHarness();
      final source = (await tester.runAsync(() async {
        FlutterSecureStorage.setMockInitialValues({});
        await h.setUp();
        addTearDown(h.tearDown);
        h.edit(0, 'platform', 'quai', 1, glossLanguage: 'fr');
        h.edit(1, 'delay', 'postponement', 1);
        await h.state.init();
        h.state.setUiLanguage('en');
        await h.state.selectWordbook(
          h.state.wordbooks.singleWhere(
            (book) => book.id == h.words.first.wordbookId,
          ),
        );
        final initial = await h.pin(ids: [h.words[0].id!, h.words[1].id!]);
        final controller = await h.state.openPinnedPracticeSession(
          initial.sessionId,
        );
        try {
          await controller.prepare();
          expect(controller.currentWord!.word, 'platform');
          expect(controller.currentWord!.displayMeaning, isEmpty);
          while (controller.question != null) {
            await controller.submit(
              PracticeSessionSubmission(
                question: controller.question!,
                entry: controller.currentWord!,
                remembered: true,
                quality: AnswerQuality.good,
                recoveryView: initial.view,
                createdAt: DateTime.now(),
                questionType: 'flashcard',
                contentSnapshotId: initial.contentSnapshot.id,
              ),
            );
          }
          return controller.checkpoint;
        } finally {
          await controller.close();
        }
      }))!;
      _mobile(tester);
      final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
      final events = h.sql.select('SELECT * FROM word_memory_events');
      expect(receipts, hasLength(2));
      final tile = find.widgetWithText(ListTile, 'platform');
      Future<void> tap(Finder finder) async {
        await _tap(tester, h, finder, settle: false);
        await h.settlePinned(tester);
      }

      await h.mount(
        tester,
        PracticeSessionPage.pinned(source),
        textScale: 1.4,
        settle: false,
      );
      await h.settlePinned(tester);
      await tap(find.text('Read a passage with this round’s words'));
      await tap(tile);
      expect(find.text(_enter), findsOneWidget);
      await _writeMeaning(tester, h, _firstMeaning);
      await tap(find.widgetWithText(ListTile, 'delay'));
      await tap(find.text('Next · 2 words selected'));
      final store = h.database.readingLibrary;
      final initial = ReadingDraft.decode(store.draft()!).targets.first;
      expect(initial.pinned, (
        session: source.sessionId,
        snapshot: source.contentSnapshot.id,
        position: 0,
      ));
      expect(initial.meaning, _firstMeaning);

      final navigator = Navigator.of(
        tester.element(find.byType(ReadingCreatePage)),
      );
      await h.drive(tester, () {
        navigator.pushAndRemoveUntil<void>(
          MaterialPageRoute<void>(builder: (_) => const ReadingLibraryPage()),
          (_) => false,
        );
      });
      await tap(find.text('Continue editing the draft'));
      await tap(find.text('Edit selected words'));
      await tap(
        find.ancestor(
          of: find.textContaining(_firstMeaning),
          matching: find.byType(ListTile),
        ),
      );
      expect(
        tester.widget<TextField>(_meaningInput()).controller!.text,
        _firstMeaning,
      );
      await _writeMeaning(tester, h, _editedMeaning);
      await tap(find.text('Apply · 2 words selected'));
      final draft = ReadingDraft.decode(store.draft()!);
      expect(draft.targets.first.meaning, _editedMeaning);
      expect(draft.targets.first.pinned, initial.pinned);
      expect(draft.targets.first.key, initial.key);
      await tester.runAsync(() async {
        expect(
          await h.state.resolveReadingPracticeWord(draft.targets.first),
          isNull,
        );
        expect(
          (await h.state.resolveReadingPracticeWord(draft.targets.last))!.word,
          'delay',
        );
        expect(
          await h.state.resolveReadingPracticeWord(
            draft.targets.last.withManualMeaning('different meaning'),
          ),
          isNull,
        );
        await expectLater(
          h.state.launchFrozenReadingPractice(
            targets: draft.targets,
            title: 'Unverified replay',
            requestId: 'fa03d822-2690-4d9e-8b8d-d1b4df618659',
            isCurrent: () => true,
          ),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'Reading practice source meaning unavailable',
            ),
          ),
        );
      });
      expect(h.sql.select('SELECT * FROM v2_practice_content_forks'), isEmpty);

      final generate = find.widgetWithText(
        FilledButton,
        'Generate this passage',
      );
      await tap(generate);
      await tap(
        find.descendant(of: find.byType(AlertDialog), matching: generate),
      );
      await tap(find.text('Open the reader'));
      await tap(find.text('Target words'));
      for (final word in ['platform', 'delay']) {
        await tap(find.widgetWithText(ListTile, word));
        await tap(find.text('Mark as unfamiliar'));
      }
      await tap(find.text('Practice marked words'));
      expect(find.text('Practice preview · 1 words'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining(_editedMeaning),
        ),
        findsOneWidget,
      );
      await tap(find.widgetWithText(FilledButton, 'Open practice'));
      final page = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(page.pinnedSession!.contentSnapshot.length, 1);
      expect(find.text('delay'), findsWidgets);
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), receipts);
      expect(h.sql.select('SELECT * FROM word_memory_events'), events);
      await h.disposeUi(tester);
    },
  );
}

void _mobile(WidgetTester tester) {
  tester.view.physicalSize = const Size(375, 667);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Finder _meaningInput() => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.byType(TextField),
);

Future<void> _writeMeaning(
  WidgetTester tester,
  PracticeRecoveryHarness h,
  String text,
) async {
  await tester.enterText(_meaningInput(), text);
  await h.tap(tester, find.widgetWithText(FilledButton, 'OK'));
}

Future<void> _tap(
  WidgetTester tester,
  PracticeRecoveryHarness h,
  Finder finder, {
  bool settle = true,
}) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      180,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await h.tap(tester, finder, settle: settle);
}

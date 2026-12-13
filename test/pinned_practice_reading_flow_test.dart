import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/repositories/reading_library_store.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_study_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_create_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';

import 'support/lexicon_package_fixture.dart';
import 'test_support/ai_study_harness.dart';
import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  testWidgets(
    'pinned result splits canonical languages and replays both marked homographs',
    (tester) async {
      final h = PinnedPracticeUiHarness();
      final requests = <Map<String, dynamic>>[];
      final lateResponse = Completer<void>();
      final ai = AiStudyHarness(
        clientFactory: () => MockClient((request) async {
          final messages =
              (jsonDecode(request.body) as Map)['messages'] as List;
          final prompt = messages.last['content'] as String;
          final payload =
              jsonDecode(prompt.split('\n').last) as Map<String, dynamic>;
          requests.add(payload);
          expect(prompt, isNot(contains('Other book')));
          expect(prompt, isNot(contains('Pinned book')));
          expect(prompt, isNot(contains('Japanese book')));
          final japanese = payload['language'] == 'ja';
          final regenerate = requests.length == 3;
          if (regenerate) await lateResponse.future;
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': jsonEncode({
                      'version': 1,
                      'title': regenerate
                          ? 'Late response'
                          : japanese
                          ? '列車の遅延のお知らせ'
                          : 'Context from the round',
                      'paragraphs': [
                        {
                          'spans': [
                            if (japanese) ...[
                              {'text': '列車の'},
                              {'text': '遅延', 'target': 0},
                              {'text': 'が発表された。'},
                            ] else ...[
                              {'text': 'First came '},
                              {'text': 'alpha', 'target': 0},
                              {'text': '. A second '},
                              {'text': 'alpha', 'target': 1},
                              {'text': ' then met '},
                              {'text': 'beta', 'target': 2},
                              {'text': ' outside.'},
                            ],
                          ],
                        },
                      ],
                      'questions': [],
                    }),
                  },
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      final source = (await tester.runAsync(() async {
        FlutterSecureStorage.setMockInitialValues({});
        await AppI18nCatalog.loadFromAssets();
        await h.setUp();
        addTearDown(h.tearDown);
        final other = await LexiconPackageFixture.create(
          p.join(h.temp.path, 'other'),
          sourceBookId: '55555555-5555-4555-8555-555555555555',
          lemma: 'alpha',
          sourceLanguage: 'EN',
        );
        final otherBook = await h.catalog.installNewBook(
          other.root.path,
          name: 'Other book',
          glossLanguage: 'zh',
        );
        final otherWord = h.database.getWordsLite(otherBook).single;
        final japanese = await LexiconPackageFixture.create(
          p.join(h.temp.path, 'japanese'),
          sourceBookId: '66666666-6666-4666-8666-666666666666',
          lemma: '遅延',
          gloss: '晚点',
          sourceLanguage: 'ja',
        );
        final japaneseBook = await h.catalog.installNewBook(
          japanese.root.path,
          name: 'Japanese book',
          glossLanguage: 'zh',
        );
        final japaneseWord = h.database.getWordsLite(japaneseBook).single;
        final task = h.database.getSpecialWordbook('task')!.id;
        for (final word in [h.words[0], otherWord, h.words[1], japaneseWord]) {
          h.database.upsertWord(task, word.toPayload());
        }
        await h.state.init();
        h.state.setUiLanguage('en');
        final details = await h.state.wordDetailsForEntry(japaneseWord);
        expect(h.state.studySensesForEntry(details).single.language, 'ja');
        await ai.enable();
        final snapshot = await h.state.capturePinnedPracticeContent(
          wordbookId: task,
          orderedIds: [
            h.words[0].id!,
            h.words[0].id!,
            otherWord.id!,
            h.words[1].id!,
            japaneseWord.id!,
          ],
        );
        final view = const PracticeSessionPreferences(
          showAnswerFeedbackDialog: false,
        ).toJsonMap();
        final controller = await h.state.startPinnedPracticeSession(
          context: PracticeRecoveryContext.pinned(
            sessionId: 'cross-book-round',
            title: 'Cross-book round',
            contentSnapshot: snapshot,
            shuffled: false,
          ),
          view: view,
        );
        try {
          await controller.prepare();
          while (controller.question != null) {
            await controller.submit(
              PracticeSessionSubmission(
                question: controller.question!,
                entry: controller.currentWord!,
                remembered: true,
                quality: controller.checkpoint.cursor == 3
                    ? AnswerQuality.hard
                    : AnswerQuality.good,
                recoveryView: view,
                createdAt: DateTime.now(),
                questionType: 'flashcard',
                contentSnapshotId: snapshot.id,
              ),
            );
          }
          return controller.checkpoint;
        } finally {
          await controller.close();
        }
      }))!;
      addTearDown(ai.controller.dispose);

      final navigator = GlobalKey<NavigatorState>();
      Future<void> mountResult() async {
        await h.drive(
          tester,
          () => tester.pumpWidget(
            ProviderScope(
              overrides: [
                appStateProvider.overrideWith((_) => h.state),
                aiStudyProvider.overrideWithValue(ai.controller),
              ],
              child: MaterialApp(
                navigatorKey: navigator,
                theme: h.previewTheme,
                home: PracticeSessionPage.pinned(source),
              ),
            ),
          ),
          settle: false,
        );
        await h.settlePinned(tester);
      }

      Future<void> tap(Finder finder) async {
        final creator = find.byType(ReadingCreatePage);
        if (finder.evaluate().isEmpty && creator.evaluate().isNotEmpty) {
          await tester.scrollUntilVisible(
            finder,
            200,
            scrollable: find
                .descendant(of: creator, matching: find.byType(Scrollable))
                .first,
          );
        }
        expect(finder, findsOneWidget);
        await h.tap(tester, finder, settle: false);
        await h.settlePinned(tester);
      }

      final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
      final events = h.sql.select('SELECT * FROM word_memory_events');
      expect(source.cursor, 5);
      expect(receipts, hasLength(5));
      await mountResult();
      await tap(find.text('Read a passage with this round’s words'));
      expect(find.text('Answered this round · 4 words'), findsOneWidget);
      final homographs = find.widgetWithText(ListTile, 'alpha');
      expect(homographs, findsNWidgets(2));
      for (final book in ['Pinned book', 'Other book']) {
        await tap(
          find.ancestor(of: find.textContaining(book), matching: homographs),
        );
      }
      await tap(find.widgetWithText(ListTile, 'beta'));
      await tap(find.widgetWithText(ListTile, '遅延'));
      await tap(find.text('Next · 4 words selected'));
      final firstPassage = find.text('Passage 1 · 3 words · English');
      final secondPassage = find.text('Passage 2 · 1 words · Japanese');
      expect(firstPassage, findsOneWidget);
      expect(secondPassage, findsOneWidget);
      final store = h.database.readingLibrary;
      final selected = ReadingDraft.decode(store.draft()!).targets;
      expect(selected.map((sense) => sense.language), ['en', 'en', 'en', 'ja']);
      expect(selected.map((sense) => sense.pinned?.position), [1, 2, 3, 4]);
      await tap(find.text('Generate this passage'));
      expect(requests, isEmpty);
      await tap(
        find.widgetWithText(FilledButton, 'Generate this passage').last,
      );
      expect(requests.single['language'], 'en');
      expect(requests.single['targets'], [
        {'id': 0, 'word': 'alpha', 'meaning': 'first'},
        {'id': 1, 'word': 'alpha', 'meaning': '礼物'},
        {'id': 2, 'word': 'beta', 'meaning': 'second'},
      ]);

      h.sql.execute(
        'CREATE TRIGGER fail_reading_save BEFORE INSERT ON ${ReadingLibraryStore.table} '
        "BEGIN SELECT RAISE(ABORT, 'injected save failure'); END",
      );
      await tap(find.text('Save to my library'));
      expect(store.list(), isEmpty);
      expect(find.text('Could not save. Tap to retry.'), findsOneWidget);
      h.sql.execute('DROP TRIGGER fail_reading_save');
      await tap(find.text('Save to my library'));
      expect(find.text('Could not save. Tap to retry.'), findsNothing);
      final saved = store.load(store.list().single.id)!.material;
      expect(saved.targets.map((sense) => sense.sourceName), [
        'Pinned book',
        'Other book',
        'Pinned book',
      ]);
      expect(saved.targets.map((sense) => sense.pinned?.position), [1, 2, 3]);
      expect(saved.language, 'en');

      final creator = find.byType(ReadingCreatePage);
      final scrollable = find
          .descendant(of: creator, matching: find.byType(Scrollable))
          .first;
      tester.state<ScrollableState>(scrollable).position.jumpTo(0);
      await h.settlePinned(tester);
      await tap(secondPassage);
      expect(requests, hasLength(1));
      await tap(find.text('Generate this passage'));
      expect(find.text('Japanese'), findsOneWidget);
      expect(find.text('遅延\n晚点'), findsOneWidget);
      expect(requests, hasLength(1));
      await tap(
        find.widgetWithText(FilledButton, 'Generate this passage').last,
      );
      expect(requests.last, {
        'version': 1,
        'language': 'ja',
        'translationLanguage': 'en',
        'genre': 'story',
        'level': 'basic',
        'length': 'brief',
        'targets': [
          {'id': 0, 'word': '遅延', 'meaning': '晚点'},
        ],
      });
      final staged = ReadingDraft.decode(store.draft()!);
      expect(staged.preview?.language, 'en');
      expect(staged.candidate?.material.language, 'ja');
      await tap(find.text('Save to my library'));
      expect(store.list(), hasLength(2));
      final promoted = ReadingDraft.decode(store.draft()!);
      expect(promoted.preview?.language, 'ja');
      expect(promoted.candidate, isNull);
      final japanese = store
          .load(store.list().singleWhere((item) => item.language == 'ja').id)!
          .material;
      expect(japanese.targets.single.pinned?.position, 4);
      expect(japanese.coveredTargets, {0});
      final legacy = StudySenseSnapshot.fromJson({
        ...japanese.targets.single.toJson(),
        'language': 'und',
      });
      final refreshed = (await tester.runAsync(
        () => h.state.readingSenseChoices(legacy),
      ))!.single;
      expect(refreshed.language, 'ja');
      expect(refreshed.pinned, legacy.pinned);

      final draft = store.draft();
      await tap(find.text('Generate another passage'));
      try {
        await h.tap(
          tester,
          find.widgetWithText(FilledButton, 'Generate this passage').last,
          settle: false,
        );
        expect(requests, hasLength(3));
        navigator.currentState!.pop();
      } finally {
        lateResponse.complete();
      }
      await h.settlePinned(tester);
      expect(store.draft(), draft);
      expect(
        store.list().map((entry) => entry.title),
        unorderedEquals([saved.title, japanese.title]),
      );

      await h.drive(tester, () async {
        await ai.controller.save(
          enabled: false,
          endpoint: ai.controller.endpoint,
          model: ai.controller.model,
        );
        navigator.currentState!.pushAndRemoveUntil<void>(
          MaterialPageRoute<void>(builder: (_) => const ReadingLibraryPage()),
          (_) => false,
        );
      });
      await tap(find.text(saved.title));
      await tap(find.text('Target words'));
      await tap(find.widgetWithText(ListTile, 'alpha').first);
      expect(find.text('first', findRichText: true), findsOneWidget);
      await tap(find.text('Mark as unfamiliar'));
      await tap(find.widgetWithText(ListTile, 'alpha').last);
      expect(find.text('礼物', findRichText: true), findsOneWidget);
      expect(find.text('Other book', findRichText: true), findsOneWidget);
      await tap(find.text('Mark as unfamiliar'));
      await tap(find.text('Practice marked words'));
      expect(find.text('Practice preview · 2 words'), findsOneWidget);
      expect(h.sql.select('SELECT * FROM v2_practice_content_forks'), isEmpty);
      await tap(find.text('Open practice'));
      final page = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      final replay = page.pinnedSession!;
      expect(replay.cursor, 0);
      expect(replay.contentSnapshot.length, 2);
      final projected = (await tester.runAsync(
        () => h.repository.readPracticeContentPositions(
          replay.contentSnapshot.id,
          [0, 1],
        ),
      ))!;
      expect(
        projected.map((word) => word.wordbookId),
        saved.targets.take(2).map((sense) => sense.wordbookId),
      );
      expect(
        projected.map((word) => word.stableIdentityKey),
        saved.targets.take(2).map((sense) => sense.identity),
      );
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), receipts);
      expect(h.sql.select('SELECT * FROM word_memory_events'), events);
      expect(requests, hasLength(3));
      await h.disposeUi(tester);
    },
  );
}

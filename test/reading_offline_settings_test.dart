import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_generation.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_page.dart';

import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppI18nCatalog.loadFromAssets);

  testWidgets(
    'changing offline options keeps the old passage as a previous preview',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final h = PracticeRecoveryHarness();
      await tester.runAsync(() async {
        await h.setUp();
        addTearDown(h.tearDown);
        await h.state.init();
        h.state.setUiLanguage('en');
        await h.seed();
      });
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = h.database.readingLibrary;
      store.saveDraft(
        ReadingDraft(
          genre: ReadingGenre.practical,
          targets: const [
            StudySenseSnapshot(
              wordbookId: 19,
              identity: 'chinese:platform',
              senseIndex: 0,
              word: '站台',
              meaning: 'train platform',
              language: 'zh',
            ),
            StudySenseSnapshot(
              wordbookId: 19,
              identity: 'chinese:delay',
              senseIndex: 0,
              word: '晚点',
              meaning: 'to run late',
              language: 'zh',
            ),
          ],
        ).encode(),
      );
      final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
      final events = h.sql.select('SELECT * FROM word_memory_events');
      await h.mount(tester, const ReadingLibraryPage(), textScale: 1.4);

      Future<void> tap(Finder finder) async {
        if (finder.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            finder,
            190,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await h.tap(tester, finder);
      }

      final resume = find.text('Continue editing the draft');
      final oldLabel = find.text('Previous passage preview');
      final materialLabel = find.text(
        'Chinese · Practical text · Local template passage',
      );
      final translationLabel = find.text('Translation language · English');
      final generate = find.widgetWithText(
        FilledButton,
        'Generate this passage',
      );
      Future<void> generateWith(String settings) async {
        await tap(generate);
        final dialog = find.byType(AlertDialog);
        expect(
          find.descendant(of: dialog, matching: find.text(settings)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: dialog, matching: translationLabel),
          findsOneWidget,
        );
        await tap(find.descendant(of: dialog, matching: generate));
      }

      Future<void> select<T>(String value) async {
        await tap(find.byType(DropdownButton<T>));
        await tap(find.text(value).hitTestable().last);
      }

      await tap(resume);
      expect(find.text('Chinese · 2 words').hitTestable(), findsOneWidget);
      await generateWith('Practical text · Basic · Brief');
      final basic = ReadingDraft.decode(store.draft()!);
      expect(basic.previewRequestKey, isNotNull);
      expect(basic.translationLanguage, isEmpty);
      expect(basic.topicPreset, ReadingTopicPreset.custom);
      expect(basic.preview!.source, ReadingMaterialSource.template);
      expect(basic.preview!.genre, ReadingGenre.practical);
      expect(basic.preview!.translationLanguage, 'en');
      expect(basic.preview!.paragraphs, hasLength(1));
      expect(oldLabel, findsNothing);
      expect(materialLabel, findsOneWidget);
      expect(translationLabel, findsOneWidget);

      await select<ReadingLevel>('Advanced');
      final changedLevel = ReadingDraft.decode(store.draft()!);
      expect(changedLevel.level, ReadingLevel.advanced);
      expect(changedLevel.previewRequestKey, basic.previewRequestKey);
      expect(oldLabel, findsOneWidget);
      await tap(find.text('More settings'));
      await select<ReadingLength>('Standard');
      final topic = find.byType(TextFormField);
      await tester.ensureVisible(topic);
      await tester.enterText(topic, 'Airport pickups');
      await tester.pumpAndSettle();
      await generateWith('Practical text · Advanced · Standard');
      expect(
        find.text(
          'No local template or dictionary examples fit this selection. Change the settings or choose other words.',
        ),
        findsOneWidget,
      );
      expect(
        ReadingDraft.decode(store.draft()!).preview!.encode(),
        basic.preview!.encode(),
      );
      await tester.ensureVisible(topic);
      await tester.enterText(topic, '');
      await tester.pumpAndSettle();

      await h.drive(tester, tester.binding.handlePopRoute);
      await tap(resume);
      final reopened = ReadingDraft.decode(store.draft()!);
      expect(reopened.previewRequestKey, basic.previewRequestKey);
      expect(reopened.length, ReadingLength.standard);
      expect(reopened.level, ReadingLevel.advanced);
      await tap(find.text('Open the reader'));
      expect(find.byType(ReadingReaderPage), findsOneWidget);
      expect(materialLabel, findsOneWidget);
      expect(translationLabel, findsOneWidget);
      await tap(find.text('Save to my library'));
      expect(store.list().single.id, basic.preview!.id);
      await h.drive(tester, tester.binding.handlePopRoute);
      expect(oldLabel, findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, 500));
      await tester.pumpAndSettle();
      await generateWith('Practical text · Advanced · Standard');
      final expanded = ReadingDraft.decode(store.draft()!);
      final candidate = expanded.candidate!;
      expect(expanded.previewRequestKey, basic.previewRequestKey);
      expect(candidate.requestKey, isNot(basic.previewRequestKey));
      expect(candidate.material.paragraphs, hasLength(3));
      expect(candidate.material.coveredTargets, {0, 1});
      expect(oldLabel, findsNothing);
      await tap(find.text('Open the reader'));
      await tap(find.text('Save to my library'));
      expect(store.list(), hasLength(2));
      await tap(find.text('Reading self-check'));
      final challenge = find.widgetWithText(ListTile, '如果晚点影响换乘，旅客要带什么去哪里？');
      expect(find.text('带原车票到一楼服务台。', findRichText: true), findsNothing);
      await tap(
        find.descendant(of: challenge, matching: find.text('Reveal answer')),
      );
      expect(find.text('带原车票到一楼服务台。', findRichText: true), findsOneWidget);
      await tap(
        find.descendant(
          of: challenge,
          matching: find.text('Go to the passage evidence'),
        ),
      );
      final saved = store.load(candidate.material.id)!;
      expect(saved.progress.paragraph, 2);
      expect(saved.progress.answers, {1});
      final text = candidate.material.paragraphs.last.text;
      final anchor = find.byWidgetPredicate(
        (widget) => widget is EditableText && widget.controller.text == text,
      );
      expect(anchor.hitTestable(), findsOneWidget);
      await tap(find.text('Show paragraph translation').last);
      expect(
        find.textContaining(
          'take your original ticket to the service desk',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        store.load(basic.preview!.id)!.material.encode(),
        basic.preview!.encode(),
      );
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), receipts);
      expect(h.sql.select('SELECT * FROM word_memory_events'), events);
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'untagged dictionary text is a current preview and stays untagged',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final h = PracticeRecoveryHarness();
      await tester.runAsync(() async {
        await h.setUp();
        addTearDown(h.tearDown);
        await h.state.init();
        h.state.setUiLanguage('en');
        await h.seed();
      });
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const example = 'La estación está abierta.';
      final store = h.database.readingLibrary;
      store.saveDraft(
        ReadingDraft(
          language: 'en',
          targets: const [
            StudySenseSnapshot(
              wordbookId: 19,
              identity: 'untagged:station',
              senseIndex: 0,
              word: 'estación',
              meaning: 'train station',
              example: example,
            ),
          ],
        ).encode(),
      );
      await h.mount(tester, const ReadingLibraryPage(), textScale: 1.4);

      Future<void> tap(Finder finder) async {
        if (finder.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            finder,
            190,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await h.tap(tester, finder);
      }

      final resume = find.text('Continue editing the draft');
      final generate = find.widgetWithText(
        FilledButton,
        'Generate this passage',
      );
      final oldLabel = find.text('Previous passage preview');
      final dictionaryLabel = find.text('Dictionary example');
      await tap(resume);
      await tap(generate);
      await tap(
        find.descendant(of: find.byType(AlertDialog), matching: generate),
      );
      final draft = ReadingDraft.decode(store.draft()!);
      final material = draft.preview!;
      expect(draft.language, 'en');
      expect(material.source, ReadingMaterialSource.dictionary);
      expect(material.language, 'und');
      expect(draft.previewRequestKey, isNotNull);
      expect(oldLabel, findsNothing);
      expect(dictionaryLabel, findsOneWidget);

      await tap(find.byType(DropdownButton<ReadingLevel>));
      await tap(find.text('Advanced').hitTestable().last);
      expect(oldLabel, findsOneWidget);
      await h.drive(tester, tester.binding.handlePopRoute);
      await tap(resume);
      await tester.scrollUntilVisible(
        oldLabel,
        190,
        scrollable: find.byType(Scrollable).first,
      );
      expect(oldLabel, findsOneWidget);
      await tap(find.text('Open the reader'));
      expect(find.byType(ReadingReaderPage), findsOneWidget);
      expect(dictionaryLabel, findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is EditableText && widget.controller.text == example,
        ),
        findsOneWidget,
      );
      await tap(find.text('Save to my library'));
      expect(store.list().single.id, material.id);
      expect(store.load(material.id)!.material.language, 'und');
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/reading_library_store.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/learning/local_reading_template.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_generation.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_notebook_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_create_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_content.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_page.dart';
import 'package:vocabulary_sleep_app/src/ui/theme/app_theme.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/word_card.dart';

import '../scripts/learning_pilot_preparation.dart';
import '../scripts/reading_crossover_pilot_fixture.dart';
import '../scripts/reading_crossover_pilot_pages.dart';
import '../test/support/lexicon_package_fixture.dart';
import '../test/support/reading_mixed_sources_fixture.dart';
import '../test/support/reading_notebook_fixture.dart';
import 'support/reading_round_fixture.dart' show readingRoundBanks;
import 'support/windows_learning_pilot_harness.dart';

const _viewport = Size(375, 667);
const _home = ValueKey('crossover-test-home');

typedef _ExpectedGroup = ({
  List<String> words,
  List<String> meanings,
  String title,
  String body,
  String question,
  String answer,
  Map<int, String> evidence,
  ({int target, String masked, String original}) recall,
});

const _groups = <String, _ExpectedGroup>{
  'X': (
    words: ['platform', 'delay', 'announce'],
    meanings: ['站台', '延误', '宣布'],
    title: '站台通知',
    body:
        'There is a delay to the 9:10 train. Staff will announce the new departure time at 9:25. Please wait on platform four for the update.',
    question: '旅客应去哪个站台，几点有更新？从文中找证据。',
    answer: '四号站台，9:25 有更新。',
    evidence: {
      1: 'Staff will announce the new departure time at 9:25.',
      2: 'Please wait on platform four for the update.',
    },
    recall: (
      target: 1,
      masked: 'There is a … to the 9:10 train.',
      original: 'There is a delay to the 9:10 train.',
    ),
  ),
  'Y': (
    words: ['counter', 'receipt', 'refund'],
    meanings: ['服务柜台', '收据', '退款'],
    title: '退款说明',
    body:
        'You can get a refund if your coach is cancelled. Show your receipt at the service counter by the main doors. Keep your ticket until the clerk has checked it.',
    question: '旅客要在哪里出示什么才能退款？从文中找证据。',
    answer: '在大门旁的服务柜台出示收据。',
    evidence: {
      1: 'Show your receipt at the service counter by the main doors.',
    },
    recall: (
      target: 2,
      masked: 'You can get a … if your coach is cancelled.',
      original: 'You can get a refund if your coach is cancelled.',
    ),
  ),
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  if (!Platform.isWindows) return;
  late WindowsLearningPilotHarness harness;
  setUpAll(() async => harness = await WindowsLearningPilotHarness.open());
  setUp(WindowsLearningPilotHarness.isolateAudioChannels);
  for (final task in ReadingCrossoverCase.values) {
    testWidgets('crossover ${task.code}', (tester) async {
      await harness.run(tester, task.code, (app, databasePath) async {
        final start = await prepareReadingCrossoverCase(app, task);
        final group = _groups[task.code.split('-').first]!;
        expect(start.words.map((word) => word.word), group.words);
        expect(start.words.map((word) => word.displayMeaning), group.meanings);
        await _mountCase(tester, app, start.page);
        final library = app.appState.readingLibrary;
        expect(library.list(), isEmpty);
        await _chooseThree(tester, group);
        if (task.reads) {
          await _checkReading(tester, group, start, library);
        } else {
          await _checkReview(tester, group);
          expect(library.list(), isEmpty);
        }
        _checkNoPracticeWrites(databasePath);
      });
    });
  }

  testWidgets('create and retell a station story with a chosen translation', (
    tester,
  ) async {
    await harness.run(tester, 'story-retell', (app, databasePath) async {
      final library = app.appState.readingLibrary;
      final material = await _createStationStory(tester, app, library);
      final id = library.list().single.id;
      await tapPilotControl(tester, find.text(material.title));
      expect(find.byType(ReadingReaderPage), findsOneWidget);
      await tapPilotControl(tester, find.text('Show paragraph translation'));
      expect(
        find.text(material.paragraphs.first.translation!, findRichText: true),
        findsOneWidget,
      );
      await tapPilotControl(tester, find.text('Target words'));
      await tapPilotControl(tester, find.widgetWithText(ListTile, 'delay'));
      await tapPilotControl(tester, find.text('Mark as unfamiliar'));
      await tapPilotControl(tester, find.text('Reading self-check'));
      await tapPilotControl(tester, find.text('Reveal answer'));
      final retell = find.text('Retell the story');
      final saved = library.load(id)!;
      await tapPilotControl(tester, retell);
      final sheet = find.byType(BottomSheet);
      final cues = tester.widgetList<Chip>(
        find.descendant(of: sheet, matching: find.byType(Chip)),
      );
      expect(
        cues.map((chip) => (chip.label as Text).textSpan!.toPlainText()),
        _groups['X']!.words,
      );
      expect(find.semantics.byLabel(material.title), findsNothing);
      await tapPilotControl(tester, find.text('Back to the story'));
      expect(sheet, findsNothing);
      expect(find.semantics.byLabel(material.title), findsOneWidget);
      expect(library.load(id)!.progress.encode(), saved.progress.encode());
      await tapPilotControl(
        tester,
        find.widgetWithText(FilledButton, 'Mark as finished'),
      );
      final finished = library.load(id)!;
      expect(finished.progress.status, ReadingStatus.finished);
      expect(finished.progress.answers, {0});
      expect(finished.progress.translations, {0});
      expect(finished.progress.unfamiliar, {1});
      expect(finished.material.encode(), material.encode());
      _checkNoPracticeWrites(databasePath);
    });
  });

  testWidgets('open an earlier preview after creating another draft', (
    tester,
  ) async {
    await harness.run(tester, 'drafts-retained', (app, databasePath) async {
      final seed = await prepareReadingCrossoverCase(
        app,
        ReadingCrossoverCase.xReading,
      );
      final state = app.appState;
      await state.selectWordbook(
        state.wordbooks.singleWhere(
          (book) => book.id == seed.words.first.wordbookId,
        ),
      );
      state.setUiLanguage('en');
      final targets = [
        for (final word in seed.words) state.studySensesForEntry(word).single,
      ];
      final generation = ReadingGeneration(
        targets: targets,
        language: 'en',
        genre: ReadingGenre.story,
        translationLanguage: 'zh',
        level: ReadingLevel.basic,
        length: ReadingLength.brief,
        topic: '',
      );
      final preview = generateLocalReading(generation)!;
      final older = ReadingDraft(
        targets: targets,
        translationLanguage: 'zh',
        topic: 'An older selection',
        preview: preview,
        previewRequestKey: generation.previewRequestKey,
      );
      final library = state.readingLibrary;
      final version = library.saveDraft(older.encode());
      await _mountCase(
        tester,
        app,
        const ReadingLibraryPage(),
        locale: const Locale('en'),
      );

      await tapPilotControl(tester, find.text('Choose a study word'));
      await tapPilotControl(tester, find.widgetWithText(ListTile, 'delay'));
      await tapPilotControl(tester, find.text('Next · 1 words selected'));
      final newer = library.loadDraft()!;
      expect(newer.version.id, isNot(version.id));
      expect(ReadingDraft.decode(newer.payload).targets.single.word, 'delay');
      expect(ReadingDraft.decode(newer.payload).preview, isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tapPilotControl(tester, find.text('Reading drafts'));
      expect(find.widgetWithText(ListTile, 'delay'), findsOneWidget);
      await tapPilotControl(
        tester,
        find.widgetWithText(ListTile, preview.title),
      );
      final theme = tester.widget<TextFormField>(find.byType(TextFormField));
      expect(theme.initialValue, older.topic);
      final read = find.text('Open the reader');
      if (read.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          read,
          170,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await tapPilotControl(tester, read);
      expect(find.byType(ReadingReaderPage), findsOneWidget);
      expect(find.semantics.byLabel(preview.title), findsOneWidget);
      await tapPilotControl(tester, find.text('Show paragraph translation'));
      expect(
        find.text(preview.paragraphs.first.translation!, findRichText: true),
        findsOneWidget,
      );
      for (var route = 0; route < 3; route++) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      expect(find.byType(ReadingLibraryPage), findsOneWidget);
      expect(library.loadDraft(id: version.id)?.payload, older.encode());
      expect(library.loadDraft(id: newer.version.id), newer);
      expect(library.list(), isEmpty);
      _checkNoPracticeWrites(databasePath);
    });
  });

  testWidgets('keep two meanings of bank and preview one original word', (
    tester,
  ) async {
    await harness.run(tester, 'bank-meanings', (app, databasePath) async {
      final fixture = await prepareLearningPilotCase(app, 1);
      final state = app.appState;
      await state.selectWordbook(
        state.wordbooks.singleWhere(
          (book) => book.id == fixture.words.single.wordbookId,
        ),
      );
      state.setUiLanguage('en');
      final library = state.readingLibrary;
      await _mountCase(
        tester,
        app,
        const ReadingLibraryPage(),
        locale: const Locale('en'),
      );
      await _selectBankMeanings(tester);
      final draft = ReadingDraft.decode(library.draft()!);
      expect(draft.targets.map((sense) => sense.meaning), ['银行', '河岸']);
      expect(draft.targets.map((sense) => sense.senseIndex), [0, 1]);
      expect(draft.targets.map((sense) => sense.wordId).toSet(), {
        fixture.words.single.id,
      });
      final material = _bankPassage(draft);
      library.save(material, progress: ReadingProgress(unfamiliar: [0, 1]));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tapPilotControl(tester, find.text(material.title));
      await tapPilotControl(tester, find.text('Practice marked words'));
      final dialog = find.byType(AlertDialog);
      Finder detail(String label) =>
          find.descendant(of: dialog, matching: find.text(label));
      expect(detail('Practice preview · 1 words'), findsOneWidget);
      final source = draft.targets.first.sourceName!;
      expect(detail('bank · 银行 · $source'), findsOneWidget);
      expect(detail('bank · 河岸 · $source'), findsOneWidget);
      await tapPilotControl(tester, detail('Cancel'));
      await tapPilotControl(
        tester,
        find.widgetWithText(FilledButton, 'Mark as finished'),
      );
      final saved = library.load(material.id)!;
      expect(saved.progress.status, ReadingStatus.finished);
      expect(saved.progress.unfamiliar, {0, 1});
      expect(saved.material.encode(), material.encode());
      _checkNoPracticeWrites(databasePath);
    });
  });

  testWidgets('mixed marked reading starts the chosen original round', (
    tester,
  ) async {
    await harness.run(tester, 'mixed-reading-sources', (
      app,
      databasePath,
    ) async {
      final seed = await _prepareMixedSources(app, databasePath);
      await _mountCase(
        tester,
        app,
        const ReadingLibraryPage(),
        locale: const Locale('en'),
      );
      await tapPilotControl(tester, find.text(mixedReadingTitle));
      await tapPilotControl(tester, find.text('Practice marked words'));
      expect(find.text('Choose a practice source'), findsOneWidget);
      expect(find.byType(RadioListTile<int>), findsNWidgets(3));
      final open = find.widgetWithText(FilledButton, 'Open practice');
      expect(tester.widget<FilledButton>(open).onPressed, isNull);
      for (final label in [
        'Original round 1 · $mixedOriginalTitle · 1 words',
        'Current word entries · 1 words',
        'Original round 2 · $mixedOriginalTitle · 1 words',
      ]) {
        expect(find.widgetWithText(RadioListTile<int>, label), findsOneWidget);
      }
      expect(find.text('outdated · removed meaning'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(RadioListTile<int>),
          matching: find.text('outdated · removed meaning'),
        ),
        findsNothing,
      );
      await tapPilotControl(
        tester,
        find.widgetWithText(
          RadioListTile<int>,
          'Original round 2 · $mixedOriginalTitle · 1 words',
        ),
      );
      expect(find.text('Practice preview · 1 words'), findsOneWidget);
      await tapPilotControl(tester, open);
      final replay = tester
          .widget<PracticeSessionPage>(find.byType(PracticeSessionPage))
          .pinnedSession!;
      expect(replay.view, seed.second.view);
      expect(replay.cursor, 0);
      expect(replay.contentSnapshot.length, 1);
      final repository = app.wordbookRepository as LexiconWordbookRepositoryV2;
      final words = await repository.readPracticeContentPositions(
        replay.contentSnapshot.id,
        [0],
      );
      expect(words.single.id, seed.material.targets[2].wordId);
      expect(words.single.stableIdentityKey, seed.material.targets[2].identity);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ReadingReaderPage), findsOneWidget);
      final saved = app.appState.readingLibrary.load(seed.material.id)!;
      expect(saved.material.encode(), seed.material.encode());
      expect(saved.progress.unfamiliar, {0, 1, 2, 3});
    }, canonicalLexicon: true);
  });

  testWidgets(
    'saving a new story from its reader promotes that draft version',
    (tester) async {
      await harness.run(tester, 'version-promotion', (app, databasePath) async {
        final store = app.appState.readingLibrary;
        final current = await _createStationStory(tester, app, store);
        final original = store.load(current.id)!;
        Future<void> tap(Finder finder) async {
          if (finder.evaluate().isEmpty) {
            await tester.scrollUntilVisible(
              finder,
              170,
              scrollable: find.byType(Scrollable).first,
            );
          }
          await tapPilotControl(tester, finder);
        }

        await tap(find.text('Continue editing the draft'));
        await tap(find.text('More settings'));
        await tap(find.byType(DropdownButton<ReadingLength>));
        await tap(find.text('Standard').hitTestable().last);
        await tap(find.text('More settings'));
        final generate = find.widgetWithText(
          FilledButton,
          'Generate this passage',
        );
        await tap(generate);
        await tap(
          find.descendant(of: find.byType(AlertDialog), matching: generate),
        );
        final staged = store.loadDraft()!;
        final draft = ReadingDraft.decode(staged.payload);
        final candidate = draft.candidate!.material;
        expect(draft.preview!.encode(), current.encode());
        expect(
          candidate.paragraphs.length,
          greaterThan(current.paragraphs.length),
        );
        expect(store.list().single.id, current.id);

        await tap(find.text('Current passage'));
        await tester.scrollUntilVisible(
          find.text('Saved to my library'),
          170,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Saved to my library'), findsOneWidget);
        await tap(find.text('New passage to save'));
        await tap(find.text('Open the reader'));
        expect(
          tester
              .widget<ReadingReaderPage>(find.byType(ReadingReaderPage))
              .saved,
          isFalse,
        );
        await tap(find.text('Save to my library'));
        expect(
          store.list().map((item) => item.id),
          unorderedEquals([current.id, candidate.id]),
        );
        final promoted = store.loadDraft()!;
        expect(promoted.version.id, staged.version.id);
        expect(promoted.version.revision, staged.version.revision + 1);
        final restored = ReadingDraft.decode(promoted.payload);
        expect(restored.preview!.encode(), candidate.encode());
        expect(restored.candidate, isNull);
        expect(
          store.load(candidate.id)!.progress.status,
          ReadingStatus.reading,
        );
        expect(
          store.load(current.id)!.progress.encode(),
          original.progress.encode(),
        );
        for (var route = 0; route < 2; route++) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }
        expect(find.byType(ReadingLibraryPage), findsOneWidget);
        _checkNoPracticeWrites(databasePath);
      });
    },
  );

  testWidgets(
    'notebook carries checked words and resolves their original senses',
    (tester) async {
      await harness.run(tester, 'notebook-selection', (
        app,
        databasePath,
      ) async {
        final state = app.appState;
        final fixture = await seedReadingNotebook(state, app.database);
        final reviewed = state.practiceTotalReviewed;
        final store = state.readingLibrary;
        await _mountCase(
          tester,
          app,
          const PracticeNotebookPage(initialReason: 'meaning'),
          locale: const Locale('en'),
        );
        Future<void> tap(Finder finder) async {
          if (finder.evaluate().isEmpty) {
            await tester.scrollUntilVisible(
              finder,
              210,
              scrollable: find.byType(Scrollable).first,
            );
          }
          await tapPilotControl(tester, finder);
        }

        await tap(find.widgetWithText(ChoiceChip, 'A-Z'));
        await tap(find.byTooltip('Batch actions'));
        await tap(find.byTooltip('Select all'));
        await tap(find.text('alto'));
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .jumpTo(0);
        await tester.pumpAndSettle();
        await tap(find.text('Create a reading passage with these words'));
        expect(find.text('Checked in the notebook · 7 words'), findsOneWidget);
        expect(find.text('Filtered notebook words · 8 words'), findsOneWidget);
        final next = find.text('Next · 7 words selected');
        await tap(next);
        expect(find.text('bank · First review book'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(store.draftCount, 0);
        await tap(next);
        await tap(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.text('land beside a river'),
          ),
        );
        final prompt = find.byType(AlertDialog);
        expect(
          find.descendant(
            of: prompt,
            matching: find.text('echo · First review book'),
          ),
          findsOneWidget,
        );
        await tester.enterText(
          find.descendant(of: prompt, matching: find.byType(TextField)),
          'a repeated sound',
        );
        await tap(
          find.descendant(of: prompt, matching: find.byType(FilledButton)),
        );
        expect(find.byType(ReadingCreatePage), findsOneWidget);
        expect(find.text('Passage 1 · 6 words · English'), findsOneWidget);
        expect(find.text('Passage 2 · 1 words · English'), findsOneWidget);
        final targets = ReadingDraft.decode(store.draft()!).targets;
        expect(targets.map((target) => target.word), [
          'bank',
          'bank',
          'bravo',
          'cedar',
          'delta',
          'echo',
          'flood',
        ]);
        expect(
          {
            for (final target in targets.where((item) => item.word == 'bank'))
              target.wordbookId: target.meaning,
          },
          {
            fixture.primaryBook: 'land beside a river',
            fixture.secondBook: 'a sloping surface',
          },
        );
        expect(state.practiceTotalReviewed, reviewed);
        expect(store.list(), isEmpty);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(PracticeNotebookPage), findsOneWidget);
      });
    },
  );
}

Future<MixedReadingSources> _prepareMixedSources(
  AppDependencies app,
  String databasePath,
) async {
  await app.maintenanceRepository.init();
  final repository = app.wordbookRepository as LexiconWordbookRepositoryV2;
  final database = app.database;
  final root = p.dirname(p.dirname(databasePath));
  final entries = <WordEntry>[];
  for (final (index, item) in readingRoundBanks.indexed) {
    final fixture = await LexiconPackageFixture.create(
      p.join(root, 'source-$index'),
      sourceBookId: 'e9ac1514-dd44-4dd5-8904-00000000000$index',
      lemma: item.word,
      gloss: item.gloss,
    );
    final book = await repository.catalog.installNewBook(
      fixture.root.path,
      name: item.source,
      glossLanguage: 'zh',
    );
    entries.add(database.getWordsLite(book).single);
  }
  app.settings
    ..saveUiLanguage('en')
    ..saveFirstRunSetupCompleted(true)
    ..saveStartupTodoPromptEnabled(false)
    ..saveRemoteResourcePrewarmCompleted(true)
    ..saveWeatherEnabled(false);
  await app.appState.init();
  return seedMixedReadingSources(app.appState, entries);
}

Future<void> _selectBankMeanings(WidgetTester tester) async {
  await tapPilotControl(tester, find.text('Choose a study word'));
  final bank = find.widgetWithText(ListTile, 'bank');
  await tapPilotControl(tester, bank);
  await tapPilotControl(tester, find.text('银行').last);
  await tapPilotControl(tester, find.text('Next · 1 words selected'));
  final menu = find.descendant(
    of: bank,
    matching: find.byWidgetPredicate((widget) => widget is PopupMenuButton),
  );
  if (menu.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      menu,
      170,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tapPilotControl(tester, menu);
  await tapPilotControl(tester, find.text('Add another meaning'));
  await tapPilotControl(tester, find.text('河岸').last);
}

ReadingMaterial _bankPassage(ReadingDraft draft) =>
    ReadingGeneration(
      targets: draft.targets,
      language: 'en',
      translationLanguage: 'en',
      genre: ReadingGenre.story,
      level: ReadingLevel.basic,
      length: ReadingLength.brief,
      topic: '',
    ).decode(
      jsonEncode({
        'version': 1,
        'title': 'Two meanings of bank',
        'paragraphs': [
          {
            'spans': [
              {'text': 'The '},
              {'text': 'bank', 'target': 0},
              {'text': ' approved the loan. She later sat on the '},
              {'text': 'bank', 'target': 1},
              {'text': '.'},
            ],
          },
        ],
        'questions': [],
      }),
    );

Future<ReadingMaterial> _createStationStory(
  WidgetTester tester,
  AppDependencies app,
  ReadingLibraryStore library,
) async {
  final seed = await prepareReadingCrossoverCase(
    app,
    ReadingCrossoverCase.xReading,
  );
  library.saveDraft(
    ReadingDraft(
      targets: [
        for (final word in seed.words)
          app.appState.studySensesForEntry(word).single,
      ],
      topic: 'An old topic to keep',
    ).encode(),
  );
  app.appState.setUiLanguage('en');
  await _mountCase(
    tester,
    app,
    const ReadingLibraryPage(),
    locale: const Locale('en'),
  );
  final resume = find.text('Continue editing the draft');
  final more = find.text('More settings');
  final translationControl = find.descendant(
    of: find.widgetWithText(ExpansionTile, 'More settings'),
    matching: find.byType(DropdownButton<String>),
  );
  await tapPilotControl(tester, resume);
  expect(find.text('English · 3 words').hitTestable(), findsOneWidget);
  await tapPilotControl(
    tester,
    find.byType(DropdownButton<ReadingTopicPreset>),
  );
  await tapPilotControl(tester, find.text('Travel').hitTestable().last);
  await tapPilotControl(tester, more);
  await tapPilotControl(tester, translationControl);
  await tapPilotControl(tester, find.text('Chinese').hitTestable().last);
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  await tapPilotControl(tester, resume);
  expect(find.text('Travel'), findsOneWidget);
  await tapPilotControl(tester, more);
  expect(tester.widget<DropdownButton<String>>(translationControl).value, 'zh');
  await tapPilotControl(tester, more);

  Future<void> tapCreateControl(Finder control) async {
    if (control.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        control,
        170,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await tapPilotControl(tester, control);
  }

  final generate = find.widgetWithText(FilledButton, 'Generate this passage');
  await tapCreateControl(generate);
  final dialog = find.byType(AlertDialog);
  Finder detail(String label) =>
      find.descendant(of: dialog, matching: find.text(label));
  expect(detail('Travel'), findsOneWidget);
  expect(detail('Translation language · Chinese'), findsOneWidget);
  expect(detail('An old topic to keep'), findsNothing);
  await tapPilotControl(
    tester,
    find.descendant(of: dialog, matching: generate),
  );
  final draft = ReadingDraft.decode(library.draft()!);
  expect(draft.translationLanguage, 'zh');
  expect(draft.topic, 'An old topic to keep');
  expect(draft.topicPreset, ReadingTopicPreset.travel);
  final material = draft.preview!;
  expect(material.title, 'Mia changes platforms');
  expect(material.source, ReadingMaterialSource.template);
  expect(material.language, 'en');
  expect(material.translationLanguage, 'zh');
  expect(material.paragraphs.first.translation, startsWith('米娅正要上车'));
  await tapCreateControl(find.text('Save to my library'));
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  return material;
}

Future<void> _mountCase(
  WidgetTester tester,
  AppDependencies app,
  Widget page, {
  Locale locale = const Locale('zh'),
}) async {
  tester.view.physicalSize = _viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: app.riverpodOverrides,
      child: app.wrapWithProviders(
        MaterialApp(
          theme: buildAppTheme(app.appState.config.appearance),
          locale: locale,
          supportedLocales: [locale],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.4)),
            child: child!,
          ),
          home: const SizedBox.expand(key: _home),
          initialRoute: '/pilot',
          routes: {'/pilot': (_) => page},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _chooseThree(WidgetTester tester, _ExpectedGroup group) async {
  final selector = find.byType(ReadingCrossoverSelectionPage);
  final context = tester.element(selector);
  expect(MediaQuery.sizeOf(context), _viewport);
  expect(MediaQuery.textScalerOf(context).scale(20), closeTo(28, .01));
  expect(find.byType(CheckboxListTile), findsNWidgets(3));
  for (final gloss in group.meanings) {
    expect(find.text(gloss), findsNothing);
  }
  expect(find.text(group.title), findsNothing);
  expect(find.text(group.question), findsNothing);
  final next = find.widgetWithText(FilledButton, '继续');
  expect(tester.widget<FilledButton>(next).onPressed, isNull);
  final checks = [
    for (final word in group.words) find.widgetWithText(CheckboxListTile, word),
  ];
  for (final check in checks.reversed) {
    await tapPilotControl(tester, check);
  }
  await tapPilotControl(tester, checks.first);
  expect(tester.widget<FilledButton>(next).onPressed, isNull);
  await tapPilotControl(tester, checks.first);
  await tapPilotControl(tester, next);
  expect(selector, findsNothing);
}

Future<void> _checkReading(
  WidgetTester tester,
  _ExpectedGroup group,
  LearningPilotStart start,
  ReadingLibraryStore library,
) async {
  expect(find.byType(ReadingCrossoverReviewPage), findsNothing);
  final reader = tester.widget<ReadingReaderPage>(
    find.byType(ReadingReaderPage),
  );
  final id = reader.reading.material.id;
  final material = library.load(id)!.material;
  expect(library.list().single.status, ReadingStatus.reading);
  expect(material.title, group.title);
  expect(material.language, 'en');
  expect(material.targets.map((target) => target.word), group.words);
  expect(material.targets.map((target) => target.meaning), group.meanings);
  expect(
    material.targets.map((target) => target.wordId),
    start.words.map((w) => w.id),
  );
  expect(
    material.targets.map((target) => target.wordbookId),
    start.words.map((w) => w.wordbookId),
  );
  expect(
    material.targets.map((target) => target.identity),
    start.words.map((w) => w.stableIdentityKey),
  );
  expect(
    material.paragraphs.map((paragraph) => paragraph.text).join(' '),
    group.body,
  );
  expect(material.coveredTargets, {0, 1, 2});
  for (final paragraph in material.paragraphs) {
    for (final span in paragraph.spans) {
      if (span.target case final index?) {
        expect(span.text, group.words[index]);
      }
    }
  }
  final question = material.questions.single;
  expect(question.prompt, group.question);
  expect(question.evidenceParagraphs, group.evidence.keys);
  for (final MapEntry(key: index, value: text) in group.evidence.entries) {
    expect(material.paragraphs[index].text, text);
  }
  final content = tester.widget<ReadingReaderContent>(
    find.byType(ReadingReaderContent),
  );
  final recall = group.recall;
  final original = find.byKey(content.anchors.first);
  await Scrollable.ensureVisible(tester.element(original), alignment: .1);
  await tester.pumpAndSettle();
  tester.semantics.tap(find.semantics.byLabel(group.words[recall.target]));
  await tester.pumpAndSettle();
  final sheet = find.byType(BottomSheet);
  Finder inSheet(String text) =>
      find.descendant(of: sheet, matching: find.text(text, findRichText: true));
  expect(inSheet('文中原句'), findsOneWidget);
  expect(inSheet(recall.original), findsOneWidget);
  await tapPilotControl(tester, inSheet('标记为还不熟'));
  expect(sheet, findsNothing);
  expect(library.load(id)!.progress.unfamiliar, {recall.target});

  expect(find.text(group.answer, findRichText: true), findsNothing);
  await tapPilotControl(tester, find.text('读后自检'));
  expect(find.text('复述故事'), findsNothing);
  final questionTile = find.widgetWithText(ListTile, group.question);
  expect(questionTile, findsOneWidget);
  expect(find.text(group.answer, findRichText: true), findsNothing);
  final labels = {
    for (final index in group.evidence.keys)
      index: group.evidence.length == 1 ? '定位原文依据' : '定位第 ${index + 1} 段依据',
  };
  for (final label in labels.values) {
    expect(find.text(label), findsNothing);
  }
  await tapPilotControl(
    tester,
    find.descendant(of: questionTile, matching: find.text('揭晓答案')),
  );
  expect(find.text(group.answer, findRichText: true), findsOneWidget);
  for (final MapEntry(key: index, value: label) in labels.entries) {
    await tapPilotControl(tester, find.text(label));
    final evidence = tester.getRect(find.byKey(content.anchors[index]));
    expect(evidence.top, inInclusiveRange(0, 140));
    expect(evidence.bottom, greaterThan(evidence.top));
    expect(library.load(id)!.progress.paragraph, index);
  }
  await tapPilotControl(
    tester,
    find.widgetWithText(ListTile, group.meanings[recall.target]),
  );
  expect(inSheet(recall.masked), findsOneWidget);
  expect(inSheet(recall.original), findsNothing);
  expect(inSheet(group.words[recall.target]), findsNothing);
  await tapPilotControl(tester, inSheet('揭晓答案'));
  expect(inSheet(recall.original), findsOneWidget);
  expect(inSheet(group.words[recall.target]), findsOneWidget);
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(sheet, findsNothing);
  await tapPilotControl(tester, find.widgetWithText(FilledButton, '标记为已读'));
  final progress = library.load(id)!.progress;
  expect(progress.status, ReadingStatus.finished);
  expect(progress.answers, {0});
}

Future<void> _checkReview(WidgetTester tester, _ExpectedGroup group) async {
  expect(find.byType(ReadingReaderPage), findsNothing);
  expect(find.text(group.title), findsNothing);
  expect(find.text(group.question), findsNothing);
  for (var index = 0; index < group.words.length; index++) {
    final card = find.byType(WordCard);
    expect(card, findsOneWidget);
    expect(tester.widget<WordCard>(card).word.word, group.words[index]);
    expect(find.text(group.words[index], findRichText: true), findsWidgets);
    expect(find.text(group.meanings[index], findRichText: true), findsWidgets);
    for (var other = 0; other < group.words.length; other++) {
      if (other == index) continue;
      expect(find.text(group.words[other]), findsNothing);
      expect(find.text(group.meanings[other]), findsNothing);
    }
    if (index + 1 < group.words.length) {
      await tapPilotControl(tester, find.byTooltip('下一个单词'));
    }
  }
  await tapPilotControl(tester, find.byTooltip('上一个单词'));
  expect(find.text(group.words[1], findRichText: true), findsWidgets);
  await tapPilotControl(tester, find.byTooltip('下一个单词'));
  await tapPilotControl(tester, find.widgetWithText(FilledButton, '完成'));
  expect(find.byKey(_home), findsOneWidget);
  expect(find.byType(WordCard), findsNothing);
}

void _checkNoPracticeWrites(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    expect(
      db.select('SELECT count(*) AS n FROM word_memory_events').single['n'],
      0,
    );
    final receipts = db.select(
      "SELECT 1 FROM sqlite_master WHERE name='practice_answer_receipts'",
    );
    if (receipts.isNotEmpty) {
      expect(
        db
            .select('SELECT count(*) AS n FROM practice_answer_receipts')
            .single['n'],
        0,
      );
    }
  } finally {
    db.dispose();
  }
}

import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/core/module_system/module_id.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_generation.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_content.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_page.dart';

import 'test_support/app_state_test_doubles.dart';
import 'test_support/practice_recovery_harness.dart';

const _title = 'Test station notice';
const _firstParagraph = '駅からのお知らせです。';
const _secondParagraph = '乗客はホームで待っています。';
const _firstTranslation = 'A translation for the notice.';
const _secondTranslation = 'A translation for the queue.';
const _answer = 'The platform next to the main entrance.';
const _storyTitle = 'A different platform';
const _storyTranslation = '米娅得知晚点后走到另一个站台。';
const _storyAnswer = 'The clerk sent her to a different platform.';
const _retellStory = 'Retell the story';

ReadingMaterial _material({
  List<ReadingParagraph>? paragraphs,
  ReadingQuestion question = const ReadingQuestion(
    'Where are the passengers?',
    _answer,
    1,
  ),
}) => ReadingMaterial(
  id: 'e1702a37-d5d4-4d23-baed-b9b18f7bc342',
  createdAt: DateTime.utc(2026, 12, 2),
  source: ReadingMaterialSource.template,
  title: _title,
  language: 'ja-JP',
  targets: const [
    StudySenseSnapshot(
      wordbookId: 5,
      identity: 'fixture:wait',
      senseIndex: 0,
      word: '待つ',
      meaning: 'stay until something happens',
      language: 'ja-JP',
      sourceName: 'Rail Japanese',
    ),
  ],
  paragraphs:
      paragraphs ??
      [
        ReadingParagraph(const [
          ReadingSpan(_firstParagraph),
        ], translation: _firstTranslation),
        ReadingParagraph(const [
          ReadingSpan('乗客はホームで'),
          ReadingSpan('待っています', target: 0),
          ReadingSpan('。'),
        ], translation: _secondTranslation),
        ReadingParagraph(const [ReadingSpan('次の電車は九時に到着します。')]),
      ],
  questions: [question],
);

ReadingMaterial _story({
  ReadingGenre genre = ReadingGenre.story,
  bool verified = true,
}) => ReadingMaterial(
  id: 'a3c14509-3867-4faa-81ee-17e3f28f0c49',
  createdAt: DateTime.utc(2026, 12, 2),
  source: ReadingMaterialSource.online,
  title: _storyTitle,
  language: 'en',
  genre: genre,
  translationLanguage: 'zh',
  targets: [
    for (final (word, meaning) in const [
      ('platform', 'train platform'),
      ('delay', 'a late departure'),
      ('announce', 'inform people'),
      ('refund', 'money returned'),
      ('wait', 'stay in place'),
    ])
      StudySenseSnapshot(
        wordbookId: 5,
        identity: 'story:$word',
        senseIndex: 0,
        word: word,
        meaning: meaning,
        language: 'en',
      ),
  ],
  paragraphs: [
    ReadingParagraph([
      const ReadingSpan('The clerk '),
      ReadingSpan(
        'announced',
        target: verified ? 2 : null,
        unverifiedTarget: verified ? null : 2,
      ),
      const ReadingSpan(' a '),
      ReadingSpan('delay', target: verified ? 1 : null),
      const ReadingSpan(' and sent Mia to another '),
      ReadingSpan('platform', target: verified ? 0 : null),
      const ReadingSpan('. A '),
      const ReadingSpan('refund', unverifiedTarget: 3),
      const ReadingSpan(' was discussed.'),
    ], translation: _storyTranslation),
  ],
  questions: const [
    ReadingQuestion('Why did Mia change platforms?', _storyAnswer, 0),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  late TrackingPlaybackService playback;
  setUpAll(AppI18nCatalog.loadFromAssets);
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    playback = TrackingPlaybackService();
    h = PracticeRecoveryHarness(playbackOverride: playback);
    await h.setUp();
  });
  tearDown(() => h.tearDown());

  Future<String> open(
    WidgetTester tester, {
    ReadingMaterial? material,
    ReadingProgress? progress,
  }) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final reading = material ?? _material();
    final id = h.database.readingLibrary.save(reading, progress: progress);
    await h.mount(tester, const ReadingLibraryPage(), textScale: 1.6);
    await h.tap(tester, find.text(reading.title));
    expect(find.byType(ReadingReaderPage), findsOneWidget);
    return id;
  }

  SemanticsFinder content(String text) => find.semantics.byPredicate((node) {
    final data = node.getSemanticsData();
    return data.label.contains(text) || data.value.contains(text);
  });

  Future<void> expose(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }

  Future<void> act(WidgetTester tester, SemanticsFinder finder) =>
      h.drive(tester, () => tester.semantics.tap(finder));

  for (final useKeyboard in [false, true]) {
    testWidgets(
      'reader resumes after ${useKeyboard ? 'keyboard' : 'accessibility'} scrolling',
      (tester) async {
        final material = _material(
          paragraphs: [
            ..._material().paragraphs,
            for (var index = 4; index <= 10; index++)
              ReadingParagraph([
                ReadingSpan(
                  'Paragraph $index. ${List.filled(12, 'Reading continues.').join(' ')}',
                ),
              ]),
          ],
        );
        final id = await open(tester, material: material);
        final store = h.database.readingLibrary;
        expect(store.load(id)!.progress.paragraph, 0);

        final scrollable = find
            .descendant(
              of: find.byType(ReadingReaderPage),
              matching: find.byType(Scrollable),
            )
            .first;
        if (useKeyboard) {
          // Focus the first reader control after the app bar's Back button.
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        } else {
          tester.semantics.scrollUp(scrollable: find.semantics.scrollable());
        }
        await tester.pumpAndSettle();
        expect(
          tester.state<ScrollableState>(scrollable).position.pixels,
          greaterThan(300),
        );
        final saved = store.load(id)!.progress.paragraph;
        expect(saved, greaterThan(0));

        await h.drive(tester, () async {
          await tester.pageBack();
          await tester.pumpAndSettle();
        });
        await h.tap(tester, find.text(material.title));
        final reader = tester.widget<ReadingReaderContent>(
          find.byType(ReadingReaderContent),
        );
        expect(
          tester.getTopLeft(find.byKey(reader.anchors[saved])).dy,
          inInclusiveRange(0, 140),
        );
        expect(store.load(id)!.progress.paragraph, saved);
        await h.disposeUi(tester);
      },
    );
  }

  testWidgets(
    'open reader restores its paragraph when reading is enabled again',
    (tester) async {
      const savedParagraph = 4;
      final material = _material(
        paragraphs: [
          ..._material().paragraphs,
          for (var index = 4; index <= 9; index++)
            ReadingParagraph([
              ReadingSpan(
                'Paragraph $index. ${List.filled(12, 'Reading continues.').join(' ')}',
              ),
            ]),
        ],
      );
      final id = await open(
        tester,
        material: material,
        progress: ReadingProgress(
          paragraph: savedParagraph,
          unfamiliar: {0},
          translations: {1},
          answers: {0},
        ),
      );
      final store = h.database.readingLibrary;
      final progress = store.load(id)!.progress.encode();
      final body = find.byType(ReadingReaderContent);
      double paragraphTop() => tester
          .getTopLeft(
            find.byKey(
              tester.widget<ReadingReaderContent>(body).anchors[savedParagraph],
            ),
          )
          .dy;

      expect(paragraphTop(), inInclusiveRange(0, 140));
      await h.drive(
        tester,
        () => h.state.setModuleEnabled(ModuleIds.studyReading, false),
      );
      expect(body, findsNothing);
      expect(store.load(id)!.progress.encode(), progress);

      await h.drive(
        tester,
        () => h.state.setModuleEnabled(ModuleIds.studyReading, true),
      );
      expect(paragraphTop(), inInclusiveRange(0, 140));
      expect(store.load(id)!.progress.encode(), progress);
      await h.disposeUi(tester);
    },
  );

  testWidgets('restoring a paragraph near the end keeps the saved anchor', (
    tester,
  ) async {
    final id = await open(tester, progress: ReadingProgress(paragraph: 2));
    final reader = tester.widget<ReadingReaderContent>(
      find.byType(ReadingReaderContent),
    );
    final scrollable = find
        .descendant(
          of: find.byType(ReadingReaderPage),
          matching: find.byType(Scrollable),
        )
        .first;
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.pixels, greaterThan(0));
    expect(position.pixels, position.maxScrollExtent);
    expect(
      tester.getTopLeft(find.byKey(reader.anchors[2])).dy,
      greaterThan(140),
    );
    expect(h.database.readingLibrary.load(id)!.progress.paragraph, 2);
    await h.disposeUi(tester);
  });

  testWidgets(
    'story retell hides the reader and returns to its saved reading state',
    (tester) async {
      final material = _story();
      final id = await open(
        tester,
        material: material,
        progress: ReadingProgress(
          answers: [0],
          translations: [0],
          unfamiliar: [1],
        ),
      );
      await expose(tester, find.text('Reading self-check'));
      await act(tester, find.semantics.byLabel('Reading self-check'));
      await expose(tester, find.text(_retellStory));
      expect(content(_storyTitle), findsOneWidget);
      expect(find.text('Hide answer'), findsOneWidget);
      final stored = h.database.readingLibrary.load(id)!;
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final offset = position.pixels;
      final retell = find.semantics.byLabel(_retellStory);
      expect(retell.evaluate().single.rect.height, greaterThanOrEqualTo(48));
      await act(tester, retell);

      final sheet = find.byType(BottomSheet);
      Finder inSheet(String text) => find.descendant(
        of: sheet,
        matching: find.text(text, findRichText: true),
      );
      final prompt = inSheet('Use these words to retell the events in order.');
      expect(prompt, findsOneWidget);
      expect(ModalRoute.of(tester.element(prompt))!.barrierColor?.a, 1);
      final cues = tester.widgetList<Chip>(
        find.descendant(of: sheet, matching: find.byType(Chip)),
      );
      expect(cues.map((chip) => (chip.label as Text).textSpan!.toPlainText()), [
        'platform',
        'delay',
        'announce',
      ]);
      for (final hidden in [
        _storyTitle,
        'The clerk ',
        'Why did Mia change platforms?',
        _storyAnswer,
        _storyTranslation,
        'inform people',
        'refund',
        'wait',
      ]) {
        expect(inSheet(hidden), findsNothing);
        expect(content(hidden), findsNothing);
      }

      final back = find.semantics.byLabel('Back to the story');
      expect(back.evaluate().single.rect.height, greaterThanOrEqualTo(48));
      await act(tester, back);
      expect(sheet, findsNothing);
      expect(content(_storyTitle), findsOneWidget);
      expect(position.pixels, closeTo(offset, 1));
      expect(find.text('Hide answer'), findsOneWidget);
      final saved = h.database.readingLibrary.load(id)!;
      expect(saved.progress.encode(), stored.progress.encode());
      expect(saved.material.encode(), stored.material.encode());
      expect(h.state.practiceTotalReviewed, 0);
      await h.disposeUi(tester);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  for (final (genre, verified) in [
    (ReadingGenre.practical, true),
    (ReadingGenre.story, false),
  ]) {
    testWidgets('retell is absent for ${genre.name} with verified=$verified', (
      tester,
    ) async {
      await open(
        tester,
        material: _story(genre: genre, verified: verified),
      );
      await expose(tester, find.text('Reading self-check'));
      await act(tester, find.semantics.byLabel('Reading self-check'));
      expect(find.text(_retellStory), findsNothing);
      expect(find.text('Why did Mia change platforms?'), findsOneWidget);
      await h.disposeUi(tester);
    });
  }

  testWidgets(
    'a saved sense quotes the exact occurrence of a complete word form',
    (tester) async {
      const first = 'We hired waiters and waited.';
      const second = 'Dr. Ito waited until 9.25 a.m. for the train.';
      const body = '$first $second A bell rang.';
      final task = ReadingGeneration(
        targets: const [
          StudySenseSnapshot(
            wordbookId: 5,
            identity: 'fixture:wait',
            senseIndex: 0,
            word: 'wait',
            meaning: 'stay until something happens',
            language: 'en',
            sourceName: 'Rail English',
          ),
        ],
        language: 'en',
        translationLanguage: 'zh',
        genre: ReadingGenre.story,
        level: ReadingLevel.basic,
        length: ReadingLength.brief,
        topic: '',
      );
      final material = task.decode(
        jsonEncode({
          'version': 1,
          'title': 'Waiting for a train',
          'paragraphs': [
            {
              'spans': [
                {'text': 'We hired '},
                {'text': 'wait', 'target': 0},
                {'text': 'ers and '},
                {'text': 'waited', 'target': 0},
                {'text': '. Dr. Ito '},
                {'text': 'waited', 'target': 0},
                {'text': ' until 9.25 a.m. for the train. A bell rang.'},
              ],
            },
          ],
          'questions': [],
        }),
      );
      await open(tester, material: material);
      final paragraph = find.byWidgetPredicate(
        (widget) => widget is EditableText && widget.controller.text == body,
      );
      await expose(tester, paragraph);
      expect(find.semantics.byLabel('waited'), findsNWidgets(2));
      Future<void> tapWord(String word, {bool last = false}) async {
        final render = tester
            .state<EditableTextState>(paragraph)
            .renderEditable;
        final start = last ? body.lastIndexOf(word) : body.indexOf(word);
        final box = render
            .getBoxesForSelection(
              TextSelection(
                baseOffset: start,
                extentOffset: start + word.length,
              ),
            )
            .first;
        await h.drive(
          tester,
          () => tester.tapAt(render.localToGlobal(box.toRect().center)),
        );
      }

      await tapWord('waiters');
      expect(find.byType(BottomSheet), findsNothing);
      await tester.pump(const Duration(milliseconds: 500));
      await tapWord('waited', last: true);
      final sheet = find.byType(BottomSheet);
      expect(sheet, findsOneWidget);
      for (final text in [
        'waited',
        'wait',
        'stay until something happens',
        'Rail English',
        'Sentence from the passage',
        second,
      ]) {
        expect(
          find.descendant(
            of: sheet,
            matching: find.text(text, findRichText: true),
          ),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(
          of: sheet,
          matching: find.text(first, findRichText: true),
        ),
        findsNothing,
      );
      final quote = tester.widget<SelectableText>(
        find.descendant(
          of: sheet,
          matching: find.widgetWithText(SelectableText, second),
        ),
      );
      final spans = quote.textSpan!.children!.cast<TextSpan>();
      expect(
        spans
            .where((span) => span.style?.fontWeight == FontWeight.w600)
            .map((span) => span.text),
        ['waited'],
      );
      await h.disposeUi(tester);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'numbered reading actions select the right paragraph and reveal only its translation',
    (tester) async {
      final id = await open(tester);
      final speak = find.text('Read this paragraph aloud');
      await expose(tester, speak.at(0));
      final plainText = content(
        _firstParagraph,
      ).evaluate().single.getSemanticsData();
      expect(
        plainText.attributedValue.attributes
            .whereType<ui.LocaleStringAttribute>()
            .map((attr) => attr.locale),
        contains(const Locale('ja', 'JP')),
      );
      final readFirst = find.semantics.byLabel('Read paragraph 1 aloud');
      expect(readFirst.evaluate().single.rect.height, greaterThanOrEqualTo(48));
      await act(tester, readFirst);

      await expose(tester, speak.at(1));
      await act(tester, find.semantics.byLabel('Read paragraph 2 aloud'));
      expect(playback.speakTextTexts, [_firstParagraph, _secondParagraph]);
      expect(playback.speakTextConfigs.map((config) => config.tts.language), [
        'ja-JP',
        'ja-JP',
      ]);
      expect(content(_firstTranslation), findsNothing);
      expect(content(_secondTranslation), findsNothing);
      final translate = find.text('Show paragraph translation');
      expect(translate, findsNWidgets(2));
      await expose(tester, translate.at(1));
      await act(
        tester,
        find.semantics.byLabel('Show translation for paragraph 2'),
      );
      await expose(tester, find.text(_secondTranslation, findRichText: true));
      expect(content(_secondTranslation), findsOneWidget);
      expect(content(_firstTranslation), findsNothing);
      expect(h.database.readingLibrary.load(id)!.progress.translations, {1});
      await expose(tester, find.text('Hide paragraph translation'));
      await act(
        tester,
        find.semantics.byLabel('Hide translation for paragraph 2'),
      );
      expect(content(_secondTranslation), findsNothing);
      expect(
        h.database.readingLibrary.load(id)!.progress.translations,
        isEmpty,
      );
      await expose(tester, find.text('Mark as finished'));
      await act(tester, find.semantics.byLabel('Mark as finished'));
      final progress = h.database.readingLibrary.load(id)!.progress;
      expect(progress.status, ReadingStatus.finished);
      expect(progress.answers, isEmpty);
      await h.disposeUi(tester);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'self-check hides the answer and exposes the evidence and target word actions',
    (tester) async {
      final id = await open(tester);
      final highlight = find.widgetWithText(
        SwitchListTile,
        'Highlight target words',
      );
      await expose(tester, highlight);
      await act(tester, find.semantics.byLabel('Highlight target words'));
      expect(tester.widget<SwitchListTile>(highlight).value, isFalse);
      final check = find.text('Reading self-check');
      await expose(tester, check);
      await act(tester, find.semantics.byLabel('Reading self-check'));
      await expose(tester, find.text('Where are the passengers?'));
      expect(content(_answer), findsNothing);
      expect(
        find.semantics.byLabel('Go to the passage evidence'),
        findsNothing,
      );
      final reveal = find.text('Reveal answer');
      await expose(tester, reveal);
      await act(tester, find.semantics.byLabel('Reveal answer'));
      await expose(tester, find.text(_answer, findRichText: true));
      expect(content(_answer), findsOneWidget);
      final evidence = find.text('Go to the passage evidence');
      await expose(tester, evidence);
      await act(tester, find.semantics.byLabel('Go to the passage evidence'));
      final occurrence = find.semantics.byLabel('待っています');
      final data = occurrence.evaluate().single.getSemanticsData();
      expect(
        data.attributedLabel.attributes
            .whereType<ui.LocaleStringAttribute>()
            .map((attr) => attr.locale),
        contains(const Locale('ja', 'JP')),
      );
      final scrollable = find.byType(Scrollable).first;
      final offset = tester.state<ScrollableState>(scrollable).position.pixels;
      await act(tester, occurrence);
      final sheet = find.byType(BottomSheet);
      expect(
        find.descendant(
          of: sheet,
          matching: find.text('待っています', findRichText: true),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: sheet,
          matching: find.text('Rail Japanese', findRichText: true),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: sheet,
          matching: find.text(_secondParagraph, findRichText: true),
        ),
        findsOneWidget,
      );
      final quoteData = content(
        _secondParagraph,
      ).evaluate().single.getSemanticsData();
      expect(
        [
          ...quoteData.attributedValue.attributes,
          ...quoteData.attributedLabel.attributes,
        ].whereType<ui.LocaleStringAttribute>().map((attr) => attr.locale),
        contains(const Locale('ja', 'JP')),
      );
      await h.drive(tester, tester.binding.handlePopRoute);
      expect(sheet, findsNothing);
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        closeTo(offset, 1),
      );

      await expose(tester, find.text('Target words'));
      await act(tester, find.semantics.byLabel('Target words'));
      await expose(tester, find.widgetWithText(ListTile, '待つ'));
      final target = find.semantics.byLabel(
        RegExp(r'^待つ\nstay until something happens'),
      );
      expect(target.evaluate().single.rect.height, greaterThanOrEqualTo(48));
      await act(tester, target);
      expect(
        find.descendant(
          of: sheet,
          matching: find.text(
            'stay until something happens',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: sheet,
          matching: find.text(_secondParagraph, findRichText: true),
        ),
        findsOneWidget,
      );
      await h.drive(tester, tester.binding.handlePopRoute);
      await expose(tester, find.text('Hide answer'));
      await act(tester, find.semantics.byLabel('Hide answer'));
      expect(content(_answer), findsNothing);
      expect(h.database.readingLibrary.load(id)!.progress.answers, isEmpty);
      expect(h.state.practiceTotalReviewed, 0);
      await h.disposeUi(tester);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'a revealed answer offers independent accessible jumps to both evidence paragraphs',
    (tester) async {
      const answer =
          'They are on the platform. The next train arrives at nine.';
      const labels = [
        'Go to evidence in paragraph 2',
        'Go to evidence in paragraph 3',
      ];
      final id = await open(
        tester,
        material: _material(
          question: ReadingQuestion.withAdditionalEvidence(
            'Where are the passengers, and when is the next train?',
            answer,
            1,
            [2],
          ),
        ),
      );
      await expose(tester, find.text('Reading self-check'));
      await act(tester, find.semantics.byLabel('Reading self-check'));
      await expose(tester, find.text('Reveal answer'));
      expect(content(answer), findsNothing);
      for (final label in labels) {
        expect(find.text(label), findsNothing);
      }
      await act(tester, find.semantics.byLabel('Reveal answer'));
      await expose(tester, find.text(answer, findRichText: true));
      expect(content(answer), findsOneWidget);

      final reader = tester.widget<ReadingReaderContent>(
        find.byType(ReadingReaderContent),
      );
      for (final (index, label) in labels.indexed) {
        await expose(tester, find.text(label));
        final action = find.semantics.byLabel(label);
        expect(action.evaluate().single.rect.height, greaterThanOrEqualTo(48));
        await act(tester, action);
        final anchor = tester.getTopLeft(find.byKey(reader.anchors[index + 1]));
        expect(anchor.dy, inInclusiveRange(0, 140));
        expect(
          h.database.readingLibrary.load(id)!.progress.paragraph,
          index + 1,
        );
      }
      await expose(tester, find.text('Hide answer'));
      await act(tester, find.semantics.byLabel('Hide answer'));
      expect(content(answer), findsNothing);
      for (final label in labels) {
        expect(find.text(label), findsNothing);
        expect(find.semantics.byLabel(label), findsNothing);
      }
      expect(h.database.readingLibrary.load(id)!.progress.answers, isEmpty);
      expect(h.state.practiceTotalReviewed, 0);
      await h.disposeUi(tester);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'context recall masks the saved word form, labels the blank and resets on reopen',
    (tester) async {
      const masked = '乗客はホームで…。';
      const meaning = 'stay until something happens';
      final id = await open(tester);
      final stored = h.database.readingLibrary.load(id)!;
      await expose(tester, find.text('Reading self-check'));
      await act(tester, find.semantics.byLabel('Reading self-check'));
      await expose(tester, find.widgetWithText(ListTile, meaning));
      final cue = find.semantics.byLabel(meaning);
      expect(cue.evaluate().single.rect.height, greaterThanOrEqualTo(48));
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final offset = position.pixels;
      final sheet = find.byType(BottomSheet);
      Finder inSheet(String text) => find.descendant(
        of: sheet,
        matching: find.text(text, findRichText: true),
      );
      await act(tester, cue);
      expect(
        inSheet('Use the context to fill in the missing word.'),
        findsOneWidget,
      );
      expect(inSheet(masked), findsOneWidget);
      expect(inSheet(_secondParagraph), findsNothing);
      expect(inSheet('待つ'), findsNothing);
      expect(
        ModalRoute.of(tester.element(inSheet(masked)))!.barrierColor?.a,
        1,
      );
      final data = content('Blank').evaluate().single.getSemanticsData();
      expect(
        [
          ...data.attributedLabel.attributes,
          ...data.attributedValue.attributes,
        ].whereType<ui.LocaleStringAttribute>().map((attr) => attr.locale),
        containsAll([const Locale('ja', 'JP'), const Locale('en')]),
      );
      final reveal = find.semantics.byLabel('Reveal answer');
      expect(reveal.evaluate().single.rect.height, greaterThanOrEqualTo(48));
      await act(tester, reveal);
      expect(inSheet(_secondParagraph), findsOneWidget);
      expect(inSheet('待つ'), findsOneWidget);
      expect(content('Blank'), findsNothing);
      await act(tester, find.semantics.byLabel('Hide answer'));
      expect(inSheet(masked), findsOneWidget);
      expect(inSheet('待つ'), findsNothing);
      await act(tester, reveal);
      await h.drive(tester, tester.binding.handlePopRoute);
      expect(position.pixels, closeTo(offset, 1));
      await act(tester, cue);
      expect(inSheet(masked), findsOneWidget);
      expect(inSheet('待つ'), findsNothing);
      await h.drive(tester, tester.binding.handlePopRoute);
      final saved = h.database.readingLibrary.load(id)!;
      expect(saved.material.encode(), stored.material.encode());
      expect(saved.progress.answers, stored.progress.answers);
      expect(h.state.practiceTotalReviewed, 0);
      await h.disposeUi(tester);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'bad evidence leaves contextual and meaning-only recall available',
    (tester) async {
      const waitMeaning = 'stay until something happens';
      const runMeaning = 'move faster than a walk';
      final generation = ReadingGeneration(
        targets: const [
          StudySenseSnapshot(
            wordbookId: 5,
            identity: 'fixture:wait',
            senseIndex: 0,
            word: 'wait',
            meaning: waitMeaning,
            language: 'en',
          ),
          StudySenseSnapshot(
            wordbookId: 5,
            identity: 'fixture:run',
            senseIndex: 0,
            word: 'run',
            meaning: runMeaning,
            language: 'en',
          ),
        ],
        language: 'en',
        translationLanguage: 'zh',
        genre: ReadingGenre.story,
        level: ReadingLevel.basic,
        length: ReadingLength.brief,
        topic: '',
      );
      final material = generation.decode(
        jsonEncode({
          'version': 1,
          'title': 'The late bus',
          'paragraphs': [
            {
              'spans': [
                {
                  'text':
                      'Tara waits for the bus every evening. Yesterday she ',
                },
                {'text': 'waited', 'target': 0},
                {'text': ' at the stop until nine.'},
              ],
            },
            {
              'spans': [
                {'text': 'Tara '},
                {'text': 'waited', 'target': 0},
                {'text': ' for the bus. Joel '},
                {'text': 'waited', 'target': 0},
                {'text': ' too, then '},
                {'text': 'ran', 'target': 1},
                {'text': ' home, where dinner awaits.'},
              ],
            },
          ],
          'questions': [
            {'prompt': 'What came next?', 'answer': 'The bus.', 'evidence': 2},
          ],
        }),
      );
      final id = await open(tester, material: material);
      await expose(tester, find.text('Reading self-check'));
      await act(tester, find.semantics.byLabel('Reading self-check'));
      expect(
        find.text('No comprehension questions are available.'),
        findsOneWidget,
      );
      expect(find.text('What came next?'), findsNothing);
      final sheet = find.byType(BottomSheet);
      Finder inSheet(String text) => find.descendant(
        of: sheet,
        matching: find.text(text, findRichText: true),
      );
      await h.tap(tester, find.widgetWithText(ListTile, waitMeaning));
      expect(
        inSheet(
          'Tara … for the bus. Joel … too, then ran home, where dinner awaits.',
        ),
        findsOneWidget,
      );
      await h.drive(tester, tester.binding.handlePopRoute);
      await h.tap(tester, find.widgetWithText(ListTile, runMeaning));
      expect(inSheet('Recall the word from its meaning.'), findsOneWidget);
      expect(inSheet(runMeaning), findsOneWidget);
      expect(inSheet('run'), findsNothing);
      await h.tap(tester, inSheet('Reveal answer'));
      expect(inSheet('run'), findsOneWidget);
      expect(inSheet('ran'), findsNothing);
      await h.drive(tester, tester.binding.handlePopRoute);
      await expose(tester, find.text('Target words'));
      await act(tester, find.semantics.byLabel('Target words'));
      await h.tap(tester, find.widgetWithText(ListTile, 'run'));
      expect(inSheet(runMeaning), findsOneWidget);
      expect(inSheet('Sentence from the passage'), findsNothing);
      expect(inSheet('ran'), findsNothing);
      await h.drive(tester, tester.binding.handlePopRoute);
      expect(
        h.database.readingLibrary.load(id)!.material.encode(),
        material.encode(),
      );
      expect(h.state.practiceTotalReviewed, 0);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'a long saved excerpt scrolls while the marking action stays reachable',
    (tester) async {
      final paragraph = ReadingParagraph([
        const ReadingSpan('乗客はホームで'),
        const ReadingSpan('待っています', target: 0),
        ReadingSpan(List.filled(240, ' 改札の案内を待つ').join()),
      ]);
      final id = await open(
        tester,
        material: _material(
          paragraphs: [
            paragraph,
            ReadingParagraph(const [ReadingSpan(_firstParagraph)]),
          ],
        ),
      );
      await expose(tester, find.text('Target words'));
      await act(tester, find.semantics.byLabel('Target words'));
      await h.tap(tester, find.widgetWithText(ListTile, '待つ'));
      final sheet = find.byType(BottomSheet);
      final scrollable = find
          .descendant(of: sheet, matching: find.byType(Scrollable))
          .first;
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(667));
      await tester.drag(scrollable, const Offset(0, -220));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      expect(sheet, findsOneWidget);
      final mark = find.semantics.byLabel('Mark as unfamiliar');
      expect(mark.evaluate().single.rect.height, greaterThanOrEqualTo(48));
      expect(find.text('Mark as unfamiliar').hitTestable(), findsOneWidget);
      await act(tester, mark);
      expect(sheet, findsNothing);
      expect(h.database.readingLibrary.load(id)!.progress.unfamiliar, {0});
      expect(h.state.practiceTotalReviewed, 0);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'long press selects passage text and the page can still scroll',
    (tester) async {
      await open(tester);
      final paragraph = find.byWidgetPredicate(
        (widget) =>
            widget is EditableText && widget.controller.text == _firstParagraph,
      );
      await expose(tester, paragraph);
      final editable = tester.state<EditableTextState>(paragraph);
      final rect = editable.renderEditable.getLocalRectForCaret(
        const TextPosition(offset: 3),
      );
      await tester.longPressAt(
        editable.renderEditable.localToGlobal(rect.center + const Offset(1, 0)),
      );
      await tester.pumpAndSettle();
      expect(editable.widget.controller.selection.isValid, isTrue);
      expect(editable.widget.controller.selection.isCollapsed, isFalse);
      expect(find.byType(BottomSheet), findsNothing);

      final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      final before = scrollable.position.pixels;
      await tester.dragFrom(const Offset(370, 550), const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(scrollable.position.pixels, greaterThan(before));
      await h.disposeUi(tester);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );
}

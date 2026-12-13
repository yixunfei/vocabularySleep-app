import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/repositories/wordbook_repository.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_generation.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_study_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_create_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_selection_page.dart';

import 'test_support/ai_study_harness.dart';
import 'test_support/practice_recovery_harness.dart';

StudySenseSnapshot _target(String word, String language) => StudySenseSnapshot(
  wordbookId: 0,
  identity: 'fixture:$word',
  senseIndex: 0,
  word: word,
  meaning: '$word meaning',
  language: language,
  sourceName: 'Fixture book',
);

class _SelectionDetailsRepository extends DatabaseWordbookRepository
    implements RevisionedWordDetails {
  _SelectionDetailsRepository(super.database);

  Completer<WordEntry?>? alphaDetails;
  int pendingReads = 0;

  @override
  String? wordDetailsRevision(WordEntry entry) =>
      entry.word == 'alpha' && alphaDetails != null ? 'alpha-test' : null;

  @override
  FutureOr<WordEntry?> hydrateWordEntry(WordEntry entry) {
    final gate = alphaDetails;
    if (entry.word == 'alpha' && gate != null) {
      pendingReads++;
      return gate.future;
    }
    return super.hydrateWordEntry(entry);
  }
}

http.Response _passageResponse(int number, Map payload) {
  final targets = payload['targets'] as List;
  final content = jsonEncode({
    'version': 1,
    'title': 'Passage fixture $number',
    'paragraphs': [
      {
        'translation': payload['translationLanguage'] == 'fr'
            ? 'Traduction du texte $number.'
            : 'Translation of passage $number.',
        'spans': [
          for (final (index, item) in targets.indexed) ...[
            {'target': index, 'text': (item as Map)['word']},
            {'text': '. '},
          ],
        ],
      },
    ],
    'questions': [],
  });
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
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  late _SelectionDetailsRepository repository;
  setUpAll(AppI18nCatalog.loadFromAssets);
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PracticeRecoveryHarness(
      createWordbookRepository: (db) =>
          repository = _SelectionDetailsRepository(db),
    );
    await h.setUp();
  });
  tearDown(() => h.tearDown());

  Future<void> tap(
    WidgetTester tester,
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

  testWidgets('changed study scope refreshes the count and its second page', (
    tester,
  ) async {
    const path = 'custom:reading-second';
    final nextBook = (await tester.runAsync(() async {
      await h.database.importWordbook(
        sourcePath: path,
        name: 'Other book',
        entries: [
          for (var index = 0; index < 21; index++)
            WordEntryPayload(
              word: 'Second word ${index + 1}',
              primaryGloss: 'Second meaning ${index + 1}',
              sortIndex: index,
              fields: const [],
            ),
        ],
      );
      await h.state.init();
      await h.state.selectWordbook(
        h.state.wordbooks.singleWhere(
          (book) => book.id == h.words.first.wordbookId,
        ),
      );
      return h.state.wordbooks.singleWhere((book) => book.path == path);
    }))!;
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await h.mount(tester, const ReadingLibraryPage(), textScale: 1.4);
    await tap(tester, find.text('Choose a study word'));
    expect(find.text('Current study scope · 2 words'), findsOneWidget);
    await tap(tester, find.text('alpha'));
    expect(find.text('Next · 1 words selected'), findsOneWidget);

    await h.drive(tester, () => h.state.selectWordbook(nextBook));
    final refresh = find.text('Study scope changed. Refresh the word list.');
    expect(refresh, findsOneWidget);
    expect(find.text('alpha'), findsNothing);
    expect(find.text('Second word 1'), findsNothing);
    await tap(tester, refresh);
    expect(find.text('Current study scope · 21 words'), findsOneWidget);
    expect(find.text('Next · 1 words selected'), findsOneWidget);
    await tap(tester, find.text('Next page'));
    expect(find.text('Second word 1'), findsNothing);
    await tap(tester, find.text('Second word 21'));
    await tap(tester, find.text('Next · 2 words selected'));
    final draft = tester
        .widget<ReadingCreatePage>(find.byType(ReadingCreatePage))
        .draft;
    expect(draft.targets.map((target) => target.word), [
      'alpha',
      'Second word 21',
    ]);
    expect(draft.targets.map((target) => target.wordbookId), [
      h.words.first.wordbookId,
      nextBook.id,
    ]);
    await h.disposeUi(tester);
  });

  testWidgets('late word details cannot add a choice from a previous source', (
    tester,
  ) async {
    final gate = Completer<WordEntry?>();
    repository.alphaDetails = gate;
    try {
      await h.mount(
        tester,
        ReadingSelectionPage(
          sources: [
            ReadingWordSource.entries('First source', [h.words.first]),
            ReadingWordSource.entries('Second source', [h.words.last]),
          ],
        ),
      );
      await tap(tester, find.text('alpha'));
      expect(repository.pendingReads, 1);
      await tap(tester, find.text('Second source · 1 words'));
      await tap(tester, find.text('beta'));
      expect(find.text('Next · 1 words selected'), findsOneWidget);
    } finally {
      gate.complete(h.words.first);
    }
    await h.drive(tester, () async {});
    expect(find.text('Next · 1 words selected'), findsOneWidget);
    await tap(tester, find.text('First source · 1 words'));
    final choice = find.descendant(
      of: find.widgetWithText(ListTile, 'alpha'),
      matching: find.byType(Checkbox),
    );
    expect(tester.widget<Checkbox>(choice).value, isFalse);
    await h.disposeUi(tester);
  });

  testWidgets(
    'mixed reading draft previews and sends one batch per confirmation',
    (tester) async {
      const english = [
        'customs',
        'ticket',
        'coach',
        'gate',
        'transfer',
        'seat',
        'arrival',
      ];
      final targets = [
        _target(english.first, 'en'),
        _target('予約', 'ja'),
        for (final word in english.skip(1)) _target(word, 'en'),
      ];
      final store = h.database.readingLibrary;
      store.saveDraft(
        ReadingDraft(
          targets: targets,
          genre: ReadingGenre.email,
          level: ReadingLevel.advanced,
          length: ReadingLength.standard,
          topic: 'A booking change',
        ).encode(),
      );
      final requests = <Map>[];
      final ai = AiStudyHarness(
        clientFactory: () => MockClient((request) async {
          final envelope = jsonDecode(request.body) as Map;
          final prompt =
              (envelope['messages'] as List).last['content'] as String;
          final payload = jsonDecode(prompt.split('\n').last) as Map;
          requests.add(payload);
          return _passageResponse(requests.length, payload);
        }),
      );
      addTearDown(ai.controller.dispose);
      await tester.runAsync(ai.enable);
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
              home: const ReadingLibraryPage(),
            ),
          ),
        ),
      );
      await tap(tester, find.text('Continue editing the draft'));

      const chips = [
        'Passage 1 · 6 words · English',
        'Passage 2 · 1 words · English',
        'Passage 3 · 1 words · Japanese',
      ];
      Future<void> move(String word, String action) async {
        final tile = find.widgetWithText(ListTile, word);
        await tester.scrollUntilVisible(
          tile,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tap(
          tester,
          find.descendant(
            of: tile,
            matching: find.byWidgetPredicate(
              (widget) => widget is PopupMenuButton,
            ),
          ),
        );
        await tap(tester, find.text(action));
      }

      Iterable<String> draftWords() =>
          ReadingDraft.decode(store.draft()!).targets.map((t) => t.word);

      // English positions can be separated by another language in storage.
      await move('ticket', 'Move up');
      expect(draftWords().take(3), ['ticket', '予約', 'customs']);

      // The last word of the first passage can move into the next passage.
      await move('seat', 'Move down');
      final reordered = [
        targets[2],
        targets[1],
        targets[0],
        ...targets.sublist(3, 6),
        targets[7],
        targets[6],
      ];
      expect(draftWords(), reordered.map((t) => t.word));
      final groups = [
        reordered.where((t) => t.language == 'en').take(6).toList(),
        [reordered.last],
        [targets[1]],
      ];
      final dialog = find.byType(AlertDialog);
      final generate = find.widgetWithText(
        FilledButton,
        'Generate this passage',
      );
      const presets = [
        ReadingTopicPreset.custom,
        ReadingTopicPreset.campus,
        ReadingTopicPreset.daily,
      ];
      const submittedTopics = ['A booking change', 'campus', 'daily life'];
      const previewTopics = ['A booking change', 'Campus life', 'Daily life'];
      final previous = find.text('Previous passage preview');
      Future<void> top() async {
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .jumpTo(0);
        await tester.pumpAndSettle();
      }

      Future<void> select<T>(String label) async {
        await top();
        await tap(tester, find.byType(DropdownButton<T>));
        await tap(tester, find.text(label).hitTestable().last);
      }

      Future<void> showPrevious() => tester.scrollUntilVisible(
        previous,
        180,
        scrollable: find.byType(Scrollable).first,
      );

      for (final (index, selected) in groups.indexed) {
        await top();
        await tap(tester, find.widgetWithText(ChoiceChip, chips[index]));
        expect(requests, hasLength(index));
        if (index > 0) {
          await showPrevious();
          expect(previous, findsOneWidget);
          expect(find.text('Passage fixture $index'), findsOneWidget);
          await select<ReadingTopicPreset>(previewTopics[index]);
        }
        if (index == 1) {
          await tap(tester, find.text('More settings'));
          await select<String>('French');
        }
        final translationLanguage = index == 0 ? 'en' : 'fr';
        final translationName = index == 0 ? 'English' : 'French';
        await tap(tester, generate);
        expect(requests, hasLength(index));
        Finder inDialog(String value) =>
            find.descendant(of: dialog, matching: find.text(value));
        expect(inDialog('test-model'), findsOneWidget);
        expect(
          inDialog('https://provider.test/v1/chat/completions'),
          findsOneWidget,
        );
        expect(inDialog('Email · Advanced · Standard'), findsOneWidget);
        expect(inDialog(previewTopics[index]), findsOneWidget);
        expect(
          inDialog('Translation language · $translationName'),
          findsOneWidget,
        );
        if (index == 1) {
          await tap(tester, inDialog('Cancel'));
          expect(requests, hasLength(index));
          await showPrevious();
          expect(previous, findsOneWidget);
          await tap(tester, generate);
        }
        for (final target in targets) {
          expect(
            inDialog('${target.word}\n${target.meaning}'),
            selected.contains(target) ? findsOneWidget : findsNothing,
          );
        }
        final previewOrder = [
          for (final target in selected)
            tester.getTopLeft(inDialog('${target.word}\n${target.meaning}')).dy,
        ];
        expect(previewOrder, orderedEquals(previewOrder.toList()..sort()));
        await tap(tester, find.descendant(of: dialog, matching: generate));
        expect(requests, hasLength(index + 1));
        expect(requests.last, {
          'version': 1,
          'language': selected.first.language,
          'translationLanguage': translationLanguage,
          'genre': 'email',
          'level': 'advanced',
          'length': 'standard',
          'topic': submittedTopics[index],
          'targets': [
            for (final (id, target) in selected.indexed)
              {'id': id, 'word': target.word, 'meaning': target.meaning},
          ],
        });
        final draft = ReadingDraft.decode(store.draft()!);
        expect(
          draft.translationLanguage,
          index == 0 ? '' : translationLanguage,
        );
        expect(draft.topicPreset, presets[index]);
        expect(draft.topic, 'A booking change');
        final generated = draft.candidate?.material ?? draft.preview;
        expect(draft.preview?.translationLanguage, 'en');
        expect(generated?.translationLanguage, translationLanguage);
        expect(
          generated?.paragraphs.single.translation,
          index == 0
              ? 'Translation of passage 1.'
              : 'Traduction du texte ${index + 1}.',
        );
        expect(
          draft.targets.map((target) => target.key),
          reordered.map((target) => target.key),
        );
        expect(
          generated?.targets.map((target) => target.key),
          selected.map((target) => target.key),
        );
        expect(previous, findsNothing);
        if (index == 0) {
          await tap(
            tester,
            find.widgetWithText(FilledButton, 'Save to my library'),
          );
          final saved = store.load(store.list().single.id)!.material;
          expect(
            saved.targets.map((target) => target.key),
            selected.map((target) => target.key),
          );
        }
        if (index == 1) {
          await h.drive(tester, () => h.state.setUiLanguage('de'));
          expect(
            find.text('Übersetzungssprache · Französisch'),
            findsOneWidget,
          );
          expect(
            find.widgetWithText(FilledButton, 'Einen weiteren Text erstellen'),
            findsOneWidget,
          );
          expect(
            ReadingDraft.decode(store.draft()!).candidate?.material.digest,
            generated?.digest,
          );
          await h.drive(tester, () => h.state.setUiLanguage('en'));
        }
      }
      await select<ReadingTopicPreset>('Custom');
      expect(
        tester.widget<TextFormField>(find.byType(TextFormField)).initialValue,
        'A booking change',
      );
      await select<String>('Same as app language');
      final reverted = ReadingDraft.decode(store.draft()!);
      expect(reverted.translationLanguage, isEmpty);
      expect(reverted.topicPreset, ReadingTopicPreset.custom);
      expect(reverted.preview?.translationLanguage, 'en');
      expect(reverted.candidate?.material.translationLanguage, 'fr');
      expect(requests, hasLength(3));
      await h.disposeUi(tester);
    },
  );

  testWidgets('leaving a reader discards its pending practice preview', (
    tester,
  ) async {
    const title = 'Unfamiliar words after reopening';
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      await h.state.init();
      await h.seed();
    });
    final alpha = h.words.first;
    final target = h.state.studySensesForEntry(alpha).single;
    final store = h.database.readingLibrary;
    final reading = store.save(
      ReadingMaterial(
        id: '0ca29910-07d6-42c8-b49b-dd378b897ac8',
        createdAt: DateTime.utc(2026, 12, 4),
        source: ReadingMaterialSource.template,
        title: title,
        language: 'en',
        targets: [target],
        paragraphs: [
          ReadingParagraph(const [
            ReadingSpan('Notice '),
            ReadingSpan('alpha', target: 0),
            ReadingSpan('.'),
          ]),
        ],
      ),
      progress: ReadingProgress(unfamiliar: [0]),
    );
    final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
    final events = h.sql.select('SELECT * FROM word_memory_events');
    final preparations = h.state.preparationIds.length;

    await h.mount(tester, const ReadingLibraryPage(), textScale: 1.4);
    await tap(tester, find.text(title));
    final reader = find.byType(ReadingReaderPage);
    final button = find.text('Practice marked words');
    final source = Completer<WordEntry?>();
    repository.alphaDetails = source;
    try {
      await tap(tester, button, settle: false);
      expect(repository.pendingReads, 1);
      final route = ModalRoute.of(tester.element(reader))!;
      await tester.pageBack();
      expect(route.isCurrent, isFalse);
      expect(route.animation!.status, isNot(AnimationStatus.dismissed));
      await tester.runAsync(() async {
        source.complete(alpha);
        await Future<void>.delayed(Duration.zero);
      });
    } finally {
      repository.alphaDetails = null;
      if (!source.isCompleted) source.complete(alpha);
    }
    await h.drive(tester, () async {});
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(ReadingLibraryPage), findsOneWidget);

    await tap(tester, find.text('Continue reading $title'));
    await tap(tester, button);
    expect(find.text('Practice preview · 1 words'), findsOneWidget);
    expect(find.text('alpha · first · Original book'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(store.load(reading)!.progress.unfamiliar, {0});
    expect(h.state.preparationIds, hasLength(preparations));
    expect(h.sql.select('SELECT * FROM practice_answer_receipts'), receipts);
    expect(h.sql.select('SELECT * FROM word_memory_events'), events);
    await h.disposeUi(tester);
  });

  for (final changeMarks in [false, true]) {
    testWidgets(
      changeMarks
          ? 'a late reading preview cannot use earlier marks with the same count'
          : 'reading five source words launches only the two marked homographs',
      (tester) async {
        const title = 'Five-word reading';
        final targets = (await tester.runAsync(() async {
          await h.database.importWordbook(
            sourcePath: 'custom:reading-five',
            name: 'Other book',
            entries: const [
              WordEntryPayload(
                word: 'alpha',
                primaryGloss: 'river edge',
                fields: [],
              ),
              WordEntryPayload(
                word: 'gamma',
                primaryGloss: 'third',
                fields: [],
              ),
              WordEntryPayload(
                word: 'delta',
                primaryGloss: 'fourth',
                fields: [],
              ),
            ],
          );
          await h.state.init();
          h.state.setUiLanguage('en');
          await h.seed();
          final other = h.state.wordbooks.singleWhere(
            (it) => it.path == 'custom:reading-five',
          );
          return [
            for (final entry in [...h.words, ...h.database.getWords(other.id)])
              h.state.studySensesForEntry(entry).single,
          ];
        }))!;
        expect(targets, hasLength(5));
        final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
        final events = h.sql.select('SELECT * FROM word_memory_events');
        final store = h.database.readingLibrary;
        final reading = store.save(
          ReadingMaterial(
            id: '345a0c3a-4fdc-4f65-a355-7e6a316f3885',
            createdAt: DateTime.utc(2026, 12, 2),
            source: ReadingMaterialSource.template,
            title: title,
            language: 'en',
            targets: targets,
            paragraphs: [
              ReadingParagraph([
                for (final (index, target) in targets.indexed) ...[
                  ReadingSpan(target.word, target: index),
                  const ReadingSpan('. '),
                ],
              ]),
            ],
          ),
        );
        tester.view.physicalSize = const Size(375, 667);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await h.mount(tester, const ReadingLibraryPage(), textScale: 1.4);
        await tap(tester, find.text(title));
        await tap(tester, find.text('Target words'));
        final homographs = find.widgetWithText(ListTile, 'alpha');
        for (final book in ['Original book', 'Other book']) {
          await tap(
            tester,
            find.ancestor(of: find.textContaining(book), matching: homographs),
          );
          await tap(tester, find.text('Mark as unfamiliar'));
        }
        expect(store.load(reading)!.progress.unfamiliar, {0, 2});
        final preview = find.text('Practice marked words');
        if (changeMarks) {
          await tester.ensureVisible(preview);
          final gate = Completer<WordEntry?>();
          repository.alphaDetails = gate;
          final preparations = h.state.preparationIds.length;
          try {
            await tap(tester, preview, settle: false);
            expect(repository.pendingReads, 1);
            await tap(
              tester,
              find.ancestor(
                of: find.textContaining('Original book'),
                matching: homographs,
              ),
              settle: false,
            );
            await tap(
              tester,
              find.text('Remove unfamiliar mark'),
              settle: false,
            );
            await tap(
              tester,
              find.widgetWithText(ListTile, 'beta'),
              settle: false,
            );
            await tap(tester, find.text('Mark as unfamiliar'), settle: false);
            expect(store.load(reading)!.progress.unfamiliar, {1, 2});
          } finally {
            repository.alphaDetails = null;
            gate.complete(h.words.first);
          }
          await h.drive(tester, () async {});
          expect(find.byType(AlertDialog), findsNothing);
          expect(
            find.text(
              'Marked words changed. Review them again before practicing.',
            ),
            findsOneWidget,
          );
          expect(h.state.preparationIds, hasLength(preparations));
        }
        await tap(tester, preview);
        expect(find.text('Practice preview · 2 words'), findsOneWidget);
        if (changeMarks) {
          expect(find.text('alpha · first · Original book'), findsNothing);
          expect(find.text('beta · second · Original book'), findsOneWidget);
        } else {
          expect(find.text('alpha · first · Original book'), findsOneWidget);
        }
        expect(find.text('alpha · river edge · Other book'), findsOneWidget);
        await tap(tester, find.widgetWithText(FilledButton, 'Open practice'));
        final practice = tester.widget<PracticeSessionPage>(
          find.byType(PracticeSessionPage),
        );
        expect(practice.words.map((word) => word.stableIdentityKey), [
          targets[changeMarks ? 1 : 0].identity,
          targets[2].identity,
        ]);
        expect(
          h.sql.select('SELECT * FROM practice_answer_receipts'),
          receipts,
        );
        expect(h.sql.select('SELECT * FROM word_memory_events'), events);
        await h.disposeUi(tester);
      },
    );
  }
}

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_study_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_page.dart';

import 'test_support/ai_study_harness.dart';
import 'test_support/pinned_practice_ui_harness.dart';
import 'test_support/practice_recovery_harness.dart';

const _shared =
    'Multiple meanings from one word entry or saved question count as one practice question.';
const _unavailable =
    'These words are unavailable for practice. Use the reading self-check or select them again.';
const _book = 'Reading senses';
const _firstMeaning = 'financial institution';
const _secondMeaning = 'land beside a river';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppI18nCatalog.loadFromAssets);

  testWidgets('two meanings can be selected, generated and edited separately', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final h = PracticeRecoveryHarness();
    await tester.runAsync(() async {
      await h.setUp();
      addTearDown(h.tearDown);
      await _prepareBank(h);
    });
    final requests = <Map<String, Object?>>[];
    final ai = AiStudyHarness(
      clientFactory: () => MockClient((request) async {
        final envelope = jsonDecode(request.body) as Map;
        final prompt = (envelope['messages'] as List).last['content'] as String;
        requests.add(
          jsonDecode(prompt.split('\n').last) as Map<String, Object?>,
        );
        return _partialPassage();
      }),
    );
    addTearDown(ai.controller.dispose);
    await tester.runAsync(ai.enable);
    _narrow(tester);
    await _mountOnline(tester, h, ai);
    final store = h.database.readingLibrary;
    Future<void> tap(Finder finder, {double scrollDelta = 180}) =>
        _tap(tester, h, finder, scrollDelta: scrollDelta);
    Future<void> actOn(String meaning, String action) async {
      final row = find.ancestor(
        of: find.text('$meaning\n$_book'),
        matching: find.widgetWithText(ListTile, 'bank'),
      );
      await tap(
        find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (widget) => widget is PopupMenuButton,
          ),
        ),
      );
      await tap(find.text(action));
    }

    await tap(find.text('Choose a study word'));
    await tap(find.widgetWithText(ListTile, 'bank'));
    await tap(find.text(_firstMeaning));
    await tap(find.text('Next · 1 words selected'));
    final original = ReadingDraft.decode(store.draft()!).targets.single;
    final sourceSenses = await tester.runAsync(
      () => h.state.readingSenseChoices(original),
    );
    expect(sourceSenses?.map((sense) => sense.meaning), [
      _firstMeaning,
      _secondMeaning,
    ]);
    await actOn(_firstMeaning, 'Add another meaning');
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text(_firstMeaning),
      ),
      findsNothing,
    );
    await tap(find.text(_secondMeaning));
    expect(
      ReadingDraft.decode(
        store.draft()!,
      ).targets.map((target) => target.meaning),
      [_firstMeaning, _secondMeaning],
    );
    await actOn(_firstMeaning, 'Add another meaning');
    final noMore = find.text(
      'No additional meanings are available for this entry.',
    );
    expect(noMore, findsOneWidget);
    await h.drive(tester, () {
      ScaffoldMessenger.of(tester.element(noMore)).removeCurrentSnackBar();
    });

    final generate = find.widgetWithText(FilledButton, 'Generate this passage');
    await tap(generate);
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('bank\n$_firstMeaning')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('bank\n$_secondMeaning')),
      findsOneWidget,
    );
    expect(requests, isEmpty);
    await tap(find.descendant(of: dialog, matching: generate));
    expect(requests.single['targets'], [
      {'id': 0, 'word': 'bank', 'meaning': _firstMeaning},
      {'id': 1, 'word': 'bank', 'meaning': _secondMeaning},
    ]);
    final missing = find.text('bank · $_secondMeaning · $_book');
    await tester.scrollUntilVisible(
      missing,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(missing, findsOneWidget);
    expect(find.text('bank · $_firstMeaning · $_book'), findsNothing);
    expect(find.text('Passage covers 1/2 targets'), findsOneWidget);
    await tap(find.text('Save to my library'));
    final saved = store.load(store.list().single.id)!.material;
    expect(saved.coveredTargets, {0});
    expect(saved.targets.map((target) => target.meaning), [
      _firstMeaning,
      _secondMeaning,
    ]);
    await h.drive(tester, tester.binding.handlePopRoute);
    await tap(find.text('Continue editing the draft'));
    await actOn(_secondMeaning, 'Delete');
    final draft = ReadingDraft.decode(store.draft()!);
    expect(draft.targets.single.meaning, _firstMeaning);
    expect(draft.preview!.digest, saved.digest);
    expect(store.load(saved.id)!.material.encode(), saved.encode());
    await h.disposeUi(tester);
  });

  for (final frozen in [false, true]) {
    testWidgets(
      'a grouped ${frozen ? 'frozen' : 'current'} source validates both meanings and launches one question',
      (tester) async {
        FlutterSecureStorage.setMockInitialValues({});
        final h = PinnedPracticeUiHarness();
        final material = (await tester.runAsync(() async {
          await h.setUp();
          addTearDown(h.tearDown);
          await h.state.init();
          await _setSecondMeaning(
            h,
            'second sense',
            'c597ac52-f109-4e07-8eeb-77bf825c9270',
          );
          return _saveMarkedPassage(h, frozen);
        }))!;
        _narrow(tester);
        await h.mount(
          tester,
          ReadingReaderPage(
            reading: h.database.readingLibrary.load(material.id)!,
          ),
          textScale: 1.4,
        );
        final preview = find.text('Practice marked words');
        final open = find.widgetWithText(FilledButton, 'Open practice');
        final practice = find.byType(PracticeSessionPage);
        List<Map<String, Object?>> rows(String table) =>
            h.sql.select(
              "SELECT 1 FROM sqlite_schema WHERE name=? AND type='table'",
              [table],
            ).isEmpty
            ? const []
            : h.sql
                  .select('SELECT * FROM $table')
                  .map(Map<String, Object?>.of)
                  .toList();
        final sessions = rows('practice_sessions');
        final receipts = rows('practice_answer_receipts');
        final events = rows('word_memory_events');
        final captures = h.repository.captureRequests.length;

        Future<void> previewBoth() async {
          await _tap(tester, h, preview);
          expect(find.text('Practice preview · 1 words'), findsOneWidget);
          expect(find.text(_shared), findsOneWidget);
          for (final sense in material.targets) {
            expect(
              find.text(
                [sense.word, sense.meaning, ?sense.sourceName].join(' · '),
              ),
              findsOneWidget,
            );
          }
          expect(find.text(_unavailable), findsNothing);
        }

        await previewBoth();
        await tester.runAsync(
          () => _setSecondMeaning(
            h,
            'changed second sense',
            '4b54c737-d720-48a9-8491-aeed840199ab',
          ),
        );
        await _tap(tester, h, open);
        expect(practice, findsNothing);
        expect(find.text(_unavailable), findsOneWidget);
        expect(rows('practice_sessions'), sessions);
        expect(h.repository.captureRequests, hasLength(captures));
        if (!frozen) {
          await _tap(
            tester,
            h,
            find.byKey(const ValueKey('practice-preparation-back')),
          );
        }
        await tester.runAsync(
          () => _setSecondMeaning(
            h,
            'second sense',
            '4b90df88-e10e-4d28-840d-b94d33625583',
          ),
        );
        await previewBoth();
        await _tap(tester, h, open);
        final replay = tester
            .widget<PracticeSessionPage>(practice)
            .pinnedSession!;
        expect(replay.contentSnapshot.length, 1);
        expect(replay.cursor, 0);
        final word = (await tester.runAsync(
          () => h.repository.readPracticeContentPositions(
            replay.contentSnapshot.id,
            [0],
          ),
        ))!.single;
        expect(word.id, material.targets.first.wordId);
        if (frozen) {
          final sources = h.sql.select(
            'SELECT positions FROM study_reading_practice_fork_v1',
          );
          expect(jsonDecode(sources.single['positions'] as String), [0]);
          expect(h.repository.captureRequests, hasLength(captures));
        } else {
          expect(h.repository.captureRequests.last.$2, [word.id]);
          expect(h.repository.captureRequests, hasLength(captures + 1));
        }
        expect(rows('practice_sessions'), hasLength(sessions.length + 1));
        expect(rows('practice_answer_receipts'), receipts);
        expect(rows('word_memory_events'), events);
        final saved = h.database.readingLibrary.load(material.id)!;
        expect(saved.material.encode(), material.encode());
        expect(saved.progress.unfamiliar, {0, 1});
        await h.disposeUi(tester);
      },
    );
  }
}

Future<void> _prepareBank(PracticeRecoveryHarness h) async {
  const path = 'custom:reading-multiple-senses';
  await h.database.importWordbook(
    sourcePath: path,
    name: _book,
    entries: const [
      WordEntryPayload(
        word: 'bank',
        primaryGloss: _firstMeaning,
        fields: [
          WordFieldItem(
            key: 'meaning',
            label: 'meaning',
            value: [_firstMeaning, _secondMeaning],
          ),
        ],
      ),
    ],
  );
  await h.state.init();
  h.state.setUiLanguage('en');
  await h.state.selectWordbook(
    h.state.wordbooks.singleWhere((book) => book.path == path),
  );
}

http.Response _partialPassage() => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {
          'content': jsonEncode({
            'version': 1,
            'title': 'A loan',
            'paragraphs': [
              {
                'spans': [
                  {'text': 'The '},
                  {'target': 0, 'text': 'bank'},
                  {'text': ' approved the loan.'},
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

Future<void> _setSecondMeaning(
  PinnedPracticeUiHarness h,
  String meaning,
  String eventId,
) async {
  final draft = await h.state.loadLexiconEditDraft(h.words.first);
  await h.state.saveLexiconEditDraft(draft, [
    LexiconOverlayOp.set(
      ['senses'],
      [
        for (final text in ['first', meaning])
          {
            'glosses': [
              {'language': 'zh', 'text': text},
            ],
          },
      ],
    ),
  ], eventId: eventId);
}

Future<List<StudySenseSnapshot>> _completeOriginal(
  PinnedPracticeUiHarness h,
) async {
  final word = h.words.first;
  final snapshot = await h.state.capturePinnedPracticeContent(
    wordbookId: word.wordbookId,
    orderedIds: [word.id!],
  );
  const session = 'multiple-senses-original';
  final view = PracticeSessionPreferences.defaults.toJsonMap();
  final controller = await h.state.startPinnedPracticeSession(
    context: PracticeRecoveryContext.pinned(
      sessionId: session,
      title: 'Original question',
      contentSnapshot: snapshot,
    ),
    view: view,
  );
  try {
    await controller.prepare();
    final entry = controller.currentWord!;
    await controller.submit(
      PracticeSessionSubmission(
        question: controller.question!,
        entry: entry,
        remembered: true,
        quality: AnswerQuality.good,
        addToWrongNotebook: false,
        createdAt: DateTime.utc(2026, 12, 2),
        recoveryView: view,
        questionType: 'flashcard',
        contentSnapshotId: snapshot.id,
      ),
    );
    return [
      for (final sense in h.state.studySensesForEntry(entry))
        sense.withPinned(session, snapshot.id, 0),
    ];
  } finally {
    await controller.close();
  }
}

Future<ReadingMaterial> _saveMarkedPassage(
  PinnedPracticeUiHarness h,
  bool frozen,
) async {
  final targets = frozen
      ? await _completeOriginal(h)
      : h.state.studySensesForEntry(
          await h.state.wordDetailsForEntry(h.words.first),
        );
  expect(targets.map((sense) => sense.meaning), ['first', 'second sense']);
  final material = ReadingMaterial(
    id: 'f91c9376-99ee-46de-a22a-54e2ddedfc67',
    createdAt: DateTime.utc(2026, 12, 2),
    source: ReadingMaterialSource.template,
    title: 'A word with two meanings',
    language: 'en',
    targets: targets,
    paragraphs: [
      ReadingParagraph(const [
        ReadingSpan('First '),
        ReadingSpan('alpha', target: 0),
        ReadingSpan(', then '),
        ReadingSpan('alpha', target: 1),
        ReadingSpan('.'),
      ]),
    ],
  );
  h.database.readingLibrary.save(
    material,
    progress: ReadingProgress(unfamiliar: [0, 1]),
  );
  return material;
}

void _narrow(WidgetTester tester) {
  tester.view.physicalSize = const Size(375, 667);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _mountOnline(
  WidgetTester tester,
  PracticeRecoveryHarness h,
  AiStudyHarness ai,
) => h.drive(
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

Future<void> _tap(
  WidgetTester tester,
  PracticeRecoveryHarness h,
  Finder finder, {
  double scrollDelta = 180,
}) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      scrollDelta,
      scrollable: find.byType(Scrollable).first,
    );
  }
  if (h is PinnedPracticeUiHarness) {
    await h.tap(tester, finder, settle: false);
    await h.settlePinned(tester);
  } else {
    await h.tap(tester, finder);
  }
}

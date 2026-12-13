import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_page.dart';

import 'support/lexicon_package_fixture.dart';
import 'support/lexicon_update_fixture.dart';
import 'test_support/pinned_practice_ui_harness.dart';

const _readingId = '66212afa-dce3-41da-aad1-2d88b7559065';
const _title = 'Two frozen meanings';
const _unavailable =
    'These words are unavailable for practice. Use the reading self-check or select them again.';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppI18nCatalog.loadFromAssets);

  testWidgets(
    'leaving after the frozen replay commit keeps the unshown session paused',
    (tester) async {
      final h = PinnedPracticeUiHarness();
      final material = (await tester.runAsync(() async {
        FlutterSecureStorage.setMockInitialValues({});
        await h.setUp();
        addTearDown(h.tearDown);
        return _saveFrozenReading(h);
      }))!;
      await h.mount(tester, const ReadingLibraryPage());
      await _tap(tester, h, find.text(_title));
      await _tap(tester, h, find.text('Practice marked words'));
      expect(find.text('Practice preview · 2 words'), findsOneWidget);

      final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
      final events = h.sql.select('SELECT * FROM word_memory_events');
      final original = material.targets.first.pinned!.session;
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      final revision = h.state.practiceRevisionListenable;
      String? launchId;
      void leaveAfterCommit() {
        final rows = h.sql.select(
          'SELECT session_id FROM practice_session_recovery WHERE session_id != ?',
          [original],
        );
        if (rows.isEmpty || launchId != null) return;
        launchId = rows.single['session_id'] as String;
        navigator.pop();
      }

      revision.addListener(leaveAfterCommit);
      try {
        await _tap(tester, h, find.text('Open practice'));
      } finally {
        revision.removeListener(leaveAfterCommit);
      }
      expect(launchId, isNotNull);
      expect(find.byType(ReadingLibraryPage), findsOneWidget);
      expect(find.byType(PracticeSessionPage), findsNothing);
      final replay = (await tester.runAsync(
        () => h.state.readPinnedPracticeRecovery(launchId!),
      ))!;
      expect(replay.status, 'paused');
      expect(replay.cursor, 0);
      final words = (await tester.runAsync(
        () => h.repository.readPracticeContentPositions(
          replay.contentSnapshot.id,
          [0, 1],
        ),
      ))!;
      expect(
        words.map((word) => word.stableIdentityKey),
        material.targets.map((sense) => sense.identity),
      );
      expect(h.database.readingLibrary.load(material.id)!.progress.unfamiliar, {
        0,
        1,
      });
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), receipts);
      expect(h.sql.select('SELECT * FROM word_memory_events'), events);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'changed and retired sources remain readable and are excluded from exact replay',
    (tester) async {
      final h = PinnedPracticeUiHarness();
      final before = (await tester.runAsync(() async {
        FlutterSecureStorage.setMockInitialValues({});
        await h.setUp();
        addTearDown(h.tearDown);
        return _saveFrozenReading(h);
      }))!;
      final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
      final events = h.sql.select('SELECT * FROM word_memory_events');
      expect(receipts, hasLength(2));
      expect(events, hasLength(2));

      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await h.mount(tester, const ReadingLibraryPage(), textScale: 1.4);
      await _tap(tester, h, find.text(_title));
      final reader = find.byType(ReadingReaderPage);
      final practice = find.byType(PracticeSessionPage);
      final preview = find.text('Practice marked words');
      final open = find.widgetWithText(FilledButton, 'Open practice');
      final sessionRows = h.sql.select('SELECT * FROM practice_sessions');

      await _tap(tester, h, preview);
      expect(find.text('Practice preview · 2 words'), findsOneWidget);
      await tester.runAsync(() async {
        final target = before.targets.last;
        final entry = h.database.getWordsLite(target.wordbookId).single;
        final draft = await h.state.loadLexiconEditDraft(entry);
        await h.state.saveLexiconEditDraft(draft, [
          LexiconOverlayOp.set(
            ['senses'],
            [
              {
                'glosses': [
                  {'language': 'zh', 'text': 'a different sense'},
                ],
              },
            ],
          ),
        ], eventId: '94690c5b-ee80-416d-b89e-c831d9c3506d');
        expect(
          (await h.state.wordDetailsForEntry(entry)).displayMeaning,
          'a different sense',
        );
      });
      await _tap(tester, h, open);
      expect(practice, findsNothing);
      expect(find.text(_unavailable), findsOneWidget);
      expect(h.sql.select('SELECT * FROM practice_sessions'), sessionRows);

      await _tap(tester, h, preview);
      expect(find.text('Practice preview · 1 words'), findsOneWidget);
      expect(find.text('alpha · first · Pinned book'), findsOneWidget);
      expect(find.text('alpha · 礼物 · Other book'), findsOneWidget);
      await _tap(tester, h, open);
      final replay = tester
          .widget<PracticeSessionPage>(practice)
          .pinnedSession!;
      expect(replay.contentSnapshot.length, 1);
      expect(replay.cursor, 0);
      expect(
        (await tester.runAsync(
          () => h.state.readPinnedPracticeRecovery(replay.sessionId),
        ))!.status,
        'active',
      );
      final entry = (await tester.runAsync(
        () => h.repository.readPracticeContentPositions(
          replay.contentSnapshot.id,
          [0],
        ),
      ))!.single;
      expect(entry.stableIdentityKey, before.targets.first.identity);
      expect(entry.displayMeaning, 'first');
      await h.drive(tester, tester.binding.handlePopRoute, settle: false);
      await h.settlePinned(tester);
      expect(reader, findsOneWidget);

      final retired = (await tester.runAsync(() async {
        final fixture = await createLexiconUpdateFixture(
          p.join(h.temp.path, 'retired-reading'),
          h.fixture,
          [2, 3],
        );
        return h.state.updateLexiconBook(
          fixture.root.path,
          wordbookId: h.words.first.wordbookId,
          expectedGeneration: 1,
          requestId: '4af66e35-979b-452c-a964-d59ae0643f7d',
        );
      }))!;
      expect(retired.retired, 1);
      expect(
        h.database.getWordsLiteByIds(h.words.first.wordbookId, [
          h.words.first.id!,
        ]),
        isEmpty,
      );
      await h.drive(tester, tester.binding.handlePopRoute, settle: false);
      await h.settlePinned(tester);
      await _tap(tester, h, find.text(_title));
      await _tap(tester, h, preview);
      expect(find.text('Practice preview · 0 words'), findsOneWidget);
      expect(tester.widget<FilledButton>(open).onPressed, isNull);
      await _tap(tester, h, find.text('Cancel'));
      await _tap(tester, h, find.text('Target words'));
      final homographs = find.widgetWithText(ListTile, 'alpha');
      await _tap(tester, h, homographs.first);
      expect(find.text('first', findRichText: true), findsOneWidget);
      final sheet = find.byType(BottomSheet);
      Finder quote(String text) => find.descendant(
        of: sheet,
        matching: find.text(text, findRichText: true),
      );
      expect(quote('The first alpha was alpha.'), findsOneWidget);
      expect(quote('Another alpha was a gift.'), findsNothing);
      await h.drive(tester, tester.binding.handlePopRoute, settle: false);
      await h.settlePinned(tester);
      await _tap(tester, h, homographs.last);
      expect(quote('Another alpha was a gift.'), findsOneWidget);
      expect(quote('The first alpha was alpha.'), findsNothing);
      await h.drive(tester, tester.binding.handlePopRoute, settle: false);
      await h.settlePinned(tester);
      await _tap(tester, h, find.text('Reading self-check'));
      await _tap(tester, h, find.text('Reveal answer'));
      expect(find.text('礼物', findRichText: true), findsWidgets);
      expect(
        h.database.readingLibrary.load(_readingId)!.material.encode(),
        before.encode(),
      );
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), receipts);
      expect(h.sql.select('SELECT * FROM word_memory_events'), events);
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'ordinary reading rechecks confirmed meanings after a queued canonical edit',
    (tester) async {
      final h = PinnedPracticeUiHarness();
      final material = (await tester.runAsync(() async {
        FlutterSecureStorage.setMockInitialValues({});
        await h.setUp();
        addTearDown(h.tearDown);
        final earlier = await _saveFrozenReading(h);
        h.repository.captureRequests.clear();
        final entries = [
          for (final source in earlier.targets)
            await h.state.wordDetailsForEntry(
              h.database.getWordsLiteByIds(source.wordbookId, [
                source.wordId!,
              ]).single,
            ),
        ];
        final material = ReadingMaterial(
          id: '05eb810d-34b9-490d-9411-2539310c704c',
          createdAt: DateTime.utc(2026, 12, 2),
          source: ReadingMaterialSource.template,
          title: 'Current meanings',
          language: 'en',
          targets: [
            for (final entry in entries)
              h.state.studySensesForEntry(entry).single,
          ],
          paragraphs: [
            ReadingParagraph(const [
              ReadingSpan('The first '),
              ReadingSpan('alpha', target: 0),
              ReadingSpan(' had a different meaning. The second '),
              ReadingSpan('alpha', target: 1),
              ReadingSpan(' was a gift.'),
            ]),
          ],
          questions: const [],
        );
        h.database.readingLibrary.save(
          material,
          progress: ReadingProgress(unfamiliar: [0, 1]),
        );
        return material;
      }))!;
      await h.mount(
        tester,
        ReadingReaderPage(
          reading: h.database.readingLibrary.load(material.id)!,
        ),
      );
      final preview = find.text('Practice marked words');
      final open = find.widgetWithText(FilledButton, 'Open practice');
      final practice = find.byType(PracticeSessionPage);
      await _tap(tester, h, preview);
      expect(find.text('Practice preview · 2 words'), findsOneWidget);
      final sessions = h.sql.select('SELECT * FROM practice_sessions');
      final launches = h.sql.select('SELECT * FROM v2_practice_launches');
      final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
      final events = h.sql.select('SELECT * FROM word_memory_events');
      expect(receipts, hasLength(2));
      expect(events, hasLength(2));

      await tester.runAsync(() async {
        final draft = await h.state.loadLexiconEditDraft(h.words.first);
        final gate = h.repository.editGate = Completer<void>();
        final editing = h.state.saveLexiconEditDraft(draft, [
          LexiconOverlayOp.set(
            ['senses'],
            [
              {
                'glosses': [
                  {'language': 'zh', 'text': 'changed first sense'},
                ],
              },
            ],
          ),
        ], eventId: '757344c2-16ab-4af8-acba-6519bf27f7ac');
        try {
          await tester.tap(open);
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(
            find.byKey(const ValueKey('practice-preparation-loading')),
            findsOneWidget,
          );
        } finally {
          gate.complete();
          h.repository.editGate = null;
          await editing;
        }
      });
      await h.settlePinned(tester);
      expect(practice, findsNothing);
      expect(find.text(_unavailable), findsOneWidget);
      expect(h.repository.captureRequests, isEmpty);
      expect(h.sql.select('SELECT * FROM practice_sessions'), sessions);
      expect(h.sql.select('SELECT * FROM v2_practice_launches'), launches);

      await _tap(
        tester,
        h,
        find.byKey(const ValueKey('practice-preparation-back')),
      );
      await _tap(tester, h, preview);
      expect(find.text('Practice preview · 1 words'), findsOneWidget);
      h.sql.execute('''
        CREATE TRIGGER fail_reading_launch BEFORE INSERT ON v2_practice_launches
        BEGIN SELECT RAISE(ABORT, 'injected reading launch failure'); END;
      ''');
      try {
        await _tap(tester, h, open);
        expect(
          find.byKey(const ValueKey('practice-preparation-failed')),
          findsOneWidget,
        );
        expect(h.sql.select('SELECT * FROM practice_sessions'), sessions);
      } finally {
        h.sql.execute('DROP TRIGGER fail_reading_launch');
      }
      final attempt = h.repository.captureRequests.single;
      final snapshots = h.sql.select(
        'SELECT * FROM v2_practice_content_snapshots',
      );
      await _tap(
        tester,
        h,
        find.byKey(const ValueKey('practice-preparation-retry')),
      );
      final replay = tester
          .widget<PracticeSessionPage>(practice)
          .pinnedSession!;
      expect(replay.contentSnapshot.length, 1);
      expect(replay.cursor, 0);
      expect(h.repository.captureRequests, hasLength(2));
      expect(h.repository.captureRequests.last.$1, attempt.$1);
      expect(h.repository.captureRequests.last.$2, [
        material.targets[1].wordId,
      ]);
      expect(
        h.sql.select('SELECT * FROM practice_sessions'),
        hasLength(sessions.length + 1),
      );
      expect(
        h.sql.select('SELECT * FROM v2_practice_launches'),
        hasLength(launches.length + 1),
      );
      expect(
        h.sql.select('SELECT * FROM v2_practice_content_snapshots'),
        snapshots,
      );
      final entry = (await tester.runAsync(
        () => h.repository.readPracticeContentPositions(
          replay.contentSnapshot.id,
          [0],
        ),
      ))!.single;
      expect(entry.stableIdentityKey, material.targets[1].identity);
      expect(entry.wordbookId, material.targets[1].wordbookId);
      expect(entry.displayMeaning, material.targets[1].meaning);
      expect(
        h.database.readingLibrary.load(material.id)!.material.encode(),
        material.encode(),
      );
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), receipts);
      expect(h.sql.select('SELECT * FROM word_memory_events'), events);
      await h.disposeUi(tester);
    },
  );
}

Future<void> _tap(
  WidgetTester tester,
  PinnedPracticeUiHarness harness,
  Finder finder,
) async {
  await harness.tap(tester, finder, settle: false);
  await harness.settlePinned(tester);
}

Future<ReadingMaterial> _saveFrozenReading(PinnedPracticeUiHarness h) async {
  final other = await LexiconPackageFixture.create(
    p.join(h.temp.path, 'other'),
    sourceBookId: '55555555-5555-4555-8555-555555555555',
    lemma: 'alpha',
  );
  final otherBook = await h.catalog.installNewBook(
    other.root.path,
    name: 'Other book',
    glossLanguage: 'zh',
  );
  final task = h.database.getSpecialWordbook('task')!.id;
  final sources = [h.words.first, h.database.getWordsLite(otherBook).single];
  for (final word in sources) {
    h.database.upsertWord(task, word.toPayload());
  }
  await h.state.init();
  final snapshot = await h.state.capturePinnedPracticeContent(
    wordbookId: task,
    orderedIds: sources.map((word) => word.id!).toList(),
  );
  const session = 'reading-original';
  final view = PracticeSessionPreferences.defaults.toJsonMap();
  final controller = await h.state.startPinnedPracticeSession(
    context: PracticeRecoveryContext.pinned(
      sessionId: session,
      title: _title,
      contentSnapshot: snapshot,
    ),
    view: view,
  );
  final frozen = <WordEntry>[];
  try {
    await controller.prepare();
    while (controller.question != null) {
      final entry = controller.currentWord!;
      frozen.add(entry);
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
    }
  } finally {
    await controller.close();
  }
  final material = ReadingMaterial(
    id: _readingId,
    createdAt: DateTime.utc(2026, 12, 2),
    source: ReadingMaterialSource.template,
    title: _title,
    language: 'en',
    targets: [
      for (final (position, entry) in frozen.indexed)
        h.state
            .studySensesForEntry(entry)
            .single
            .withPinned(session, snapshot.id, position),
    ],
    paragraphs: [
      ReadingParagraph(const [
        ReadingSpan('The first alpha was '),
        ReadingSpan('alpha', target: 0),
        ReadingSpan('. Another '),
        ReadingSpan('alpha', target: 1),
        ReadingSpan(' was a gift.'),
      ]),
    ],
    questions: const [
      ReadingQuestion('What did the second alpha refer to?', '礼物', 0),
    ],
  );
  h.database.readingLibrary.save(
    material,
    progress: ReadingProgress(unfamiliar: [0, 1]),
  );
  return material;
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/core/module_system/module_id.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/models/wordbook.dart';
import 'package:vocabulary_sleep_app/src/repositories/reading_library_store.dart';
import 'package:vocabulary_sleep_app/src/repositories/wordbook_repository.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_archive.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_generation.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_study_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_create_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_page.dart';

import 'test_support/practice_recovery_harness.dart';
import 'test_support/ai_study_harness.dart';

const id = '3e79f1bc-5852-491f-953b-9b2c83517b9e';

class _GatedImportRepository extends DatabaseWordbookRepository {
  _GatedImportRepository(super.database, this.ready);

  final Future<void> ready;

  @override
  Future<int> importWordbookFileAsync({
    required String filePath,
    required String name,
    void Function(int processedEntries, int? totalEntries)? onProgress,
  }) async {
    await ready;
    return super.importWordbookFileAsync(
      filePath: filePath,
      name: name,
      onProgress: onProgress,
    );
  }
}

ReadingMaterial material({
  String title = 'Train notice',
  String? sourceName,
  ReadingGenre? genre,
  String? translationLanguage,
  String word = 'wait',
  Iterable<ReadingQuestion> questions = const [
    ReadingQuestion('Where are the passengers?', 'Platform four.', 1),
  ],
}) => ReadingMaterial(
  id: id,
  createdAt: DateTime.utc(2026, 12, 2),
  source: ReadingMaterialSource.template,
  title: title,
  language: 'en',
  genre: genre,
  translationLanguage: translationLanguage,
  targets: [
    StudySenseSnapshot(
      wordbookId: 52,
      identity: 'wb:52|id:87',
      senseIndex: 1,
      word: word,
      meaning: 'stay in a place until an event',
      language: 'en',
      sourceName: sourceName,
    ),
  ],
  paragraphs: [
    ReadingParagraph(const [ReadingSpan('We regret to announce a delay.')]),
    ReadingParagraph(const [
      ReadingSpan('Passengers are '),
      ReadingSpan('waiting', target: 0),
      ReadingSpan(' on platform four.'),
    ], translation: '旅客正在四号站台等候。'),
  ],
  questions: questions,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'version 1 summaries migrate without changing payload, digest or progress',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      ReadingLibraryStore.createSchema(db);
      final store = ReadingLibraryStore(db);
      final legacy = material(word: 'Wait');
      expect((jsonDecode(legacy.encode()) as Map)['questions'], [
        {
          'prompt': 'Where are the passengers?',
          'answer': 'Platform four.',
          'evidence': 1,
        },
      ]);
      final progress = ReadingProgress(
        status: ReadingStatus.reading,
        openedAt: 100,
        paragraph: 1,
        translations: [1],
      );
      store.save(legacy, progress: progress);
      final table = ReadingLibraryStore.table;
      for (final column in ['language', 'genre', 'target_words']) {
        db.execute('ALTER TABLE $table DROP COLUMN $column');
      }
      final old = ReadingArchive.snapshot(db).single;
      expect(old.material.genre, isNull);
      expect(old.material.translationLanguage, isNull);
      expect(old.material.digest, legacy.digest);
      expect(old.material.questions.single.evidenceParagraphs, [1]);
      expect(old.progress.encode(), progress.encode());

      ReadingLibraryStore.createSchema(db);
      ReadingLibraryStore.createSchema(db);
      final migrated = store.list(recent: true, query: 'WAIT').single;
      expect(migrated.id, legacy.id);
      expect(migrated.language, 'en');
      expect(migrated.genre, isNull);
      expect(migrated.targetWords, ['Wait']);
      expect(migrated.status, ReadingStatus.reading);
      expect(store.save(legacy), legacy.id);
      expect(store.load(legacy.id)!.material.encode(), legacy.encode());
      expect(store.load(legacy.id)!.progress.encode(), progress.encode());

      db.execute('UPDATE $table SET payload=?', ['broken']);
      expect(store.list().single.targetWords, ['Wait']);
      expect(() => store.load(legacy.id), throwsFormatException);
    },
  );

  test(
    'archive round trip preserves progress, remaps conflicts and rejects invalid references',
    () async {
      final source = sqlite3.openInMemory();
      final target = sqlite3.openInMemory();
      addTearDown(source.dispose);
      addTearDown(target.dispose);
      for (final db in [source, target]) {
        db.execute('PRAGMA foreign_keys=ON');
        ReadingLibraryStore.createSchema(db);
      }
      final from = ReadingLibraryStore(source);
      final to = ReadingLibraryStore(target);
      final questions = [
        ReadingQuestion.withAdditionalEvidence(
          'What happened and where are the passengers?',
          'There is a delay. They are on platform four.',
          0,
          [1],
        ),
      ];
      final original = material(
        sourceName: 'Rail vocabulary',
        genre: ReadingGenre.practical,
        translationLanguage: 'zh',
        questions: questions,
      );
      expect(material().digest, isNot(original.digest));
      expect(
        material(
          sourceName: 'Renamed wordbook',
          genre: original.genre,
          translationLanguage: original.translationLanguage,
          questions: questions,
        ).digest,
        original.digest,
      );
      expect(
        ReadingMaterial.decode(material().encode()).targets.single.sourceName,
        isNull,
      );
      from.save(original);
      from.updateProgress(
        original,
        ReadingProgress(
          status: ReadingStatus.finished,
          paragraph: 1,
          openedAt: 100,
          unfamiliar: [0],
          answers: [0],
          translations: [1],
        ),
      );
      from.rename(id, 'My train notice', expectedDigest: original.digest);
      to.save(material(title: 'Different content with same ID'));

      final bytes = ReadingArchive.encode(from);
      final entries = (await ReadingArchive.previewStream(
        Stream.value(bytes),
      ))!;
      final remapped = to.merge(entries).single;
      expect(remapped, isNot(id));
      expect(to.merge(entries), [remapped]);
      expect(to.list(query: 'WAIT'), hasLength(2));
      expect(
        to.list(status: ReadingStatus.finished).single.title,
        'My train notice',
      );
      expect(to.load(remapped)!.progress.paragraph, 1);
      expect(to.load(remapped)!.progress.unfamiliar, {0});
      expect(to.load(remapped)!.progress.answers, {0});
      expect(to.load(remapped)!.material.genre, ReadingGenre.practical);
      expect(to.load(remapped)!.material.translationLanguage, 'zh');
      expect(to.load(remapped)!.material.digest, original.digest);
      expect(to.load(remapped)!.material.questions.single.evidenceParagraphs, [
        0,
        1,
      ]);
      expect(
        to.load(remapped)!.material.targets.single.sourceName,
        'Rail vocabulary',
      );
      expect(to.list(recent: true).single.id, remapped);
      expect(to.list(recent: true).single.genre, ReadingGenre.practical);
      expect(to.list(recent: true).single.targetWords, ['wait']);

      final archive = jsonDecode(utf8.decode(bytes)) as Map;
      final entry = (archive['materials'] as List).single as Map;
      (entry['progress'] as Map)['paragraph'] = 99;
      await expectLater(
        ReadingArchive.previewStream(
          Stream.value(utf8.encode(jsonEncode(archive))),
        ),
        throwsFormatException,
      );
      archive['version'] = 99;
      expect(
        await ReadingArchive.previewStream(
          Stream.value(utf8.encode(jsonEncode(archive))),
        ),
        isNull,
      );
      to.delete(remapped, expectedDigest: original.digest);
      expect(to.list(query: 'wait').single.id, id);
      expect(
        target.select('SELECT * FROM ${ReadingLibraryStore.indexTable}'),
        hasLength(1),
      );
    },
  );

  test(
    'ordinary backups include reading and a legacy restore retains local reading',
    () async {
      final root = await Directory.systemTemp.createTemp('reading-backup-');
      final db = await AppDatabaseService.createIsolated(
        '${root.path}${Platform.pathSeparator}reading.db',
      );
      addTearDown(() async {
        db.dispose();
        await root.delete(recursive: true);
      });
      final backup = await db.createSafetyBackup(reason: 'reading_legacy');
      final legacy = sqlite3.open(backup);
      try {
        legacy.execute('DROP TABLE ${ReadingLibraryStore.indexTable}');
        legacy.execute('DROP TABLE ${ReadingLibraryStore.table}');
      } finally {
        legacy.dispose();
      }
      final notice = material(
        genre: ReadingGenre.practical,
        translationLanguage: 'zh',
        questions: [
          ReadingQuestion.withAdditionalEvidence(
            'What happened and where are the passengers?',
            'There is a delay. They are on platform four.',
            1,
            [0],
          ),
        ],
      );
      db.readingLibrary.save(notice);
      db.readingLibrary.updateProgress(notice, ReadingProgress(paragraph: 1));
      final full = await db.createSafetyBackup(reason: 'reading_full');
      expect(await db.previewBackupReadingCount(full), 1);
      expect(await db.previewBackupReadingCount(backup), 0);
      await db.restoreSafetyBackup(backup);
      expect(db.readingLibrary.load(id)!.progress.paragraph, 1);
      db.readingLibrary.delete(id, expectedDigest: notice.digest);
      await db.restoreSafetyBackup(full);
      expect(db.readingLibrary.load(id)!.progress.paragraph, 1);
      expect(db.readingLibrary.load(id)!.material.translationLanguage, 'zh');
      expect(
        db.readingLibrary
            .load(id)!
            .material
            .questions
            .single
            .evidenceParagraphs,
        [1, 0],
      );
      expect(db.readingLibrary.list().single.genre, ReadingGenre.practical);

      final damaged = sqlite3.open(full);
      try {
        damaged.execute('UPDATE ${ReadingLibraryStore.indexTable} SET word=?', [
          'incorrect',
        ]);
      } finally {
        damaged.dispose();
      }
      await expectLater(
        db.previewBackupReadingCount(full),
        throwsFormatException,
      );
      await expectLater(db.restoreSafetyBackup(full), throwsFormatException);
      expect(db.readingLibrary.load(id)!.progress.paragraph, 1);
      expect(await File(backup).exists(), isTrue);
    },
  );

  testWidgets('library opens offline at a saved paragraph on a narrow screen', (
    tester,
  ) async {
    final h = PracticeRecoveryHarness();
    await tester.runAsync(() async {
      await AppI18nCatalog.loadFromAssets();
      await h.setUp();
    });
    addTearDown(h.tearDown);
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    h.state.setUiLanguage('en');
    final notice = material(sourceName: 'Rail vocabulary');
    h.database.readingLibrary.save(
      notice,
      progress: ReadingProgress(paragraph: 1),
    );
    await h.drive(
      tester,
      () => tester.pumpWidget(
        ProviderScope(
          overrides: [appStateProvider.overrideWith((_) => h.state)],
          child: MaterialApp(
            theme: h.previewTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.6)),
              child: child!,
            ),
            home: const ReadingLibraryPage(),
          ),
        ),
      ),
    );
    await h.tap(tester, find.text('Train notice'));
    expect(find.text('Platform four.', findRichText: true), findsNothing);
    expect(
      h.database.readingLibrary.load(id)!.progress.status,
      ReadingStatus.reading,
    );
    final paragraph = find.byWidgetPredicate(
      (widget) =>
          widget is EditableText &&
          widget.controller.text == 'Passengers are waiting on platform four.',
    );
    await tester.ensureVisible(paragraph);
    final editable = tester.state<EditableTextState>(paragraph).renderEditable;
    final caret = editable.getLocalRectForCaret(const TextPosition(offset: 17));
    await h.drive(tester, () async {
      await tester.tapAt(editable.localToGlobal(caret.center));
      await tester.pumpAndSettle();
    });
    expect(find.text('waiting', findRichText: true), findsOneWidget);
    expect(find.text('Rail vocabulary', findRichText: true), findsOneWidget);
    expect(
      find.text('stay in a place until an event', findRichText: true),
      findsOneWidget,
    );
    await h.tap(tester, find.text('Mark as unfamiliar'));
    expect(h.database.readingLibrary.load(id)!.progress.unfamiliar, {0});
    await h.tap(tester, find.text('Practice marked words'));
    expect(find.text('Practice preview · 0 words'), findsOneWidget);
    expect(
      find.text(
        'These words are unavailable for practice. Use the reading self-check or select them again.',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Open practice'),
          )
          .onPressed,
      isNull,
    );
    await h.tap(tester, find.text('Cancel'));
    await h.tap(tester, find.text('Show paragraph translation'));
    expect(find.text('旅客正在四号站台等候。', findRichText: true), findsOneWidget);
    await h.tap(tester, find.text('Reading self-check'));
    expect(find.text('Platform four.', findRichText: true), findsNothing);
    await h.tap(tester, find.text('Reveal answer').first);
    expect(find.text('Platform four.', findRichText: true), findsOneWidget);
    await h.tap(tester, find.text('Mark as finished'));
    expect(
      h.database.readingLibrary.load(id)!.progress.status,
      ReadingStatus.finished,
    );
    expect(
      h.sql.select(
        "SELECT 1 FROM sqlite_master WHERE name='practice_answer_receipts'",
      ),
      isEmpty,
    );
    expect(h.sql.select('SELECT * FROM word_memory_events'), isEmpty);
    expect(h.state.isModuleEnabled(ModuleIds.studyReading), isTrue);
    await h.drive(tester, () async {
      h.state.setModuleEnabled(ModuleIds.practice, false);
      await tester.pumpAndSettle();
    });
    expect(find.text('Practice marked words'), findsNothing);
    await h.drive(tester, () async {
      h.state.setModuleEnabled(ModuleIds.studyReading, false);
      await tester.pumpAndSettle();
    });
    expect(
      h.database.readingLibrary.load(id)!.progress.status,
      ReadingStatus.finished,
    );
    await h.drive(tester, () async {
      h.state.setModuleEnabled(ModuleIds.studyReading, true);
      await tester.pumpAndSettle();
    });
    expect(find.text('Finished'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });

  testWidgets('saved previews reopen the library version even with a new ID', (
    tester,
  ) async {
    final h = PracticeRecoveryHarness();
    await tester.runAsync(() async {
      await AppI18nCatalog.loadFromAssets();
      await h.setUp();
    });
    addTearDown(h.tearDown);
    h.state.setUiLanguage('en');
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final passage = material(sourceName: 'Rail vocabulary');
    final draft = ReadingDraft(targets: passage.targets, preview: passage);
    final store = h.database.readingLibrary;
    final reader = find.byType(ReadingReaderPage);
    final open = find.text('Open the reader');
    final save = find.widgetWithText(FilledButton, 'Save to my library');
    final saved = find.widgetWithText(FilledButton, 'Saved to my library');

    Future<void> openReader() async {
      if (open.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          open,
          200,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await h.tap(tester, open);
    }

    await h.mount(tester, ReadingCreatePage(draft: draft), textScale: 1.4);
    await openReader();
    expect(tester.widget<ReadingReaderPage>(reader).saved, isFalse);
    await h.tap(tester, save);
    expect(store.list().map((item) => item.id), [passage.id]);
    await h.drive(tester, tester.binding.handlePopRoute);
    expect(tester.widget<FilledButton>(saved).onPressed, isNull);
    expect(save, findsNothing);

    final progress = store
        .load(passage.id)!
        .progress
        .copyWith(
          status: ReadingStatus.finished,
          paragraph: 1,
          openedAt: 1,
          unfamiliar: [0],
          translations: [1],
          answers: [0],
        );
    const renamed = 'Renamed train notice';
    store.rename(passage.id, renamed, expectedDigest: passage.digest);
    store.updateProgress(passage, progress);
    final alias = passage.withId('127c730d-895c-4c74-ac48-f47f353e88d1');
    store.saveDraft(
      draft.copyWith(preview: alias).encode(),
      previous: store.loadDraft()!.version,
    );
    await h.mount(tester, const ReadingLibraryPage(), textScale: 1.4);
    await h.tap(tester, find.text('Continue editing the draft'));
    expect(
      tester
          .widget<ReadingCreatePage>(find.byType(ReadingCreatePage))
          .draft
          .preview!
          .id,
      alias.id,
    );
    await openReader();
    final reopened = tester.widget<ReadingReaderPage>(reader);
    expect(reopened.saved, isTrue);
    expect(reopened.reading.material.id, passage.id);
    expect(reopened.reading.progress.encode(), progress.encode());
    expect(find.widgetWithText(AppBar, renamed), findsOneWidget);
    expect(save, findsNothing);
    expect(find.text('旅客正在四号站台等候。', findRichText: true), findsOneWidget);
    await h.tap(tester, find.text('Reading self-check'));
    expect(find.text('Platform four.', findRichText: true), findsOneWidget);
    await h.tap(tester, find.text('Target words'));
    await h.tap(tester, find.widgetWithText(ListTile, 'wait'));
    expect(find.text('Remove unfamiliar mark'), findsOneWidget);
    final updated = store.load(passage.id)!.progress;
    expect(updated.openedAt, greaterThan(progress.openedAt));
    expect(
      updated.copyWith(openedAt: progress.openedAt).encode(),
      progress.encode(),
    );
    expect(store.list().map((item) => item.id), [passage.id]);
    await h.disposeUi(tester);
  });

  for (final background in [false, true]) {
    testWidgets(
      background
          ? 'hiding during a scroll saves the paragraph before another frame'
          : 'leaving during a scroll saves the visible paragraph',
      (tester) async {
        final h = PracticeRecoveryHarness();
        await tester.runAsync(() async {
          await AppI18nCatalog.loadFromAssets();
          await h.setUp();
        });
        addTearDown(h.tearDown);
        Future<void> changeLifecycle(AppLifecycleState state) =>
            tester.binding.defaultBinaryMessenger.handlePlatformMessage(
              SystemChannels.lifecycle.name,
              const StringCodec().encodeMessage(state.toString()),
              null,
            );
        if (background) {
          addTearDown(() => changeLifecycle(AppLifecycleState.resumed));
        }
        tester.view.physicalSize = const Size(375, 667);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        h.state.setUiLanguage('en');
        final passage = ReadingMaterial(
          id: id,
          createdAt: DateTime.utc(2026, 12, 2),
          source: ReadingMaterialSource.template,
          title: 'Long passage',
          language: 'en',
          targets: material().targets,
          paragraphs: [
            for (var index = 0; index < 5; index++)
              ReadingParagraph([
                if (index == 0) const ReadingSpan('Wait', target: 0),
                ReadingSpan(
                  ' Paragraph ${index + 1}. ${List.filled(24, 'Reading continues.').join(' ')}',
                ),
              ], translation: index == 1 ? 'Second paragraph translation' : null),
          ],
          questions: material().questions,
        );
        final store = h.database.readingLibrary;
        store.save(
          passage,
          progress: ReadingProgress(
            unfamiliar: [0],
            translations: [1],
            answers: [0],
          ),
        );
        final navigator = GlobalKey<NavigatorState>();
        Future<void> mountLibrary() => h.drive(
          tester,
          () => tester.pumpWidget(
            ProviderScope(
              overrides: [appStateProvider.overrideWith((_) => h.state)],
              child: MaterialApp(
                navigatorKey: navigator,
                theme: h.previewTheme,
                home: const ReadingLibraryPage(),
              ),
            ),
          ),
        );
        await mountLibrary();
        await h.tap(tester, find.text(passage.title));
        final beforeDrag = store.load(id)!.progress;
        final drag = await tester.startGesture(const Offset(220, 575));
        await drag.moveBy(const Offset(0, -90));
        await drag.moveBy(const Offset(0, -900));
        await tester.pump();
        final scrollable = find
            .descendant(
              of: find.byType(ReadingReaderPage),
              matching: find.byType(Scrollable),
            )
            .first;
        expect(
          tester.state<ScrollableState>(scrollable).position.pixels,
          greaterThan(800),
        );
        expect(store.load(id)!.progress.paragraph, 0);
        if (background) {
          await changeLifecycle(AppLifecycleState.hidden);
        } else {
          navigator.currentState!.pop();
        }
        final saved = store.load(id)!.progress;
        expect(saved.paragraph, greaterThan(0));
        expect(
          saved.copyWith(paragraph: beforeDrag.paragraph).encode(),
          beforeDrag.encode(),
        );
        if (background) {
          await changeLifecycle(AppLifecycleState.paused);
          await tester.pumpWidget(const SizedBox.shrink());
          await drag.cancel();
          await changeLifecycle(AppLifecycleState.resumed);
          await mountLibrary();
        } else {
          await drag.up();
          await h.drive(tester, () async {
            await tester.pumpAndSettle();
          });
        }
        await h.tap(tester, find.text(passage.title));
        expect(store.load(id)!.progress.paragraph, saved.paragraph);
        expect(tester.takeException(), isNull);
        await h.disposeUi(tester);
      },
    );
  }

  testWidgets(
    'ordinary result saves three cross-book words and replays exactly one marked entry',
    (tester) async {
      final importGate = Completer<void>();
      final h = PracticeRecoveryHarness(
        createWordbookRepository: (db) =>
            _GatedImportRepository(db, importGate.future),
      );
      final requests = <Map>[];
      final ai = AiStudyHarness(
        clientFactory: () => MockClient((request) async {
          final envelope = jsonDecode(request.body) as Map;
          final question =
              (envelope['messages'] as List).last['content'] as String;
          expect(question, isNot(contains('Original book')));
          expect(question, isNot(contains('River book')));
          final payload = jsonDecode(question.split('\n').last) as Map;
          requests.add(payload);
          final words = payload['targets'] as List;
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': jsonEncode({
                      'version': 1,
                      'title': 'Context check',
                      'paragraphs': [
                        {
                          'spans': [
                            {'text': 'Recall '},
                            for (final (index, item) in words.indexed) ...[
                              {'target': index, 'text': item['word']},
                              {'text': '. '},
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
          );
        }),
      );
      late Wordbook otherBook;
      late List<WordEntry> queue;
      final recovered = (await tester.runAsync(() async {
        FlutterSecureStorage.setMockInitialValues({});
        await AppI18nCatalog.loadFromAssets();
        await h.setUp();
        await h.database.importWordbook(
          sourcePath: 'custom:reading-river',
          name: 'River book',
          entries: const [
            WordEntryPayload(
              word: 'alpha',
              primaryGloss: 'river edge',
              fields: [],
            ),
          ],
        );
        otherBook = h.database.getWordbooks().singleWhere(
          (book) => book.path == 'custom:reading-river',
        );
        final river = h.database.getWords(otherBook.id).single;
        queue = [h.words.first, h.words.first, river, h.words.last];
        await h.state.init();
        h.state.setUiLanguage('en');
        h.state.updatePracticeSessionPreferences(
          showAnswerFeedbackDialog: false,
        );
        await h.seed(
          queue: queue,
          answered: 4,
          shuffled: false,
          qualities: [
            AnswerQuality.again,
            AnswerQuality.good,
            AnswerQuality.hard,
            AnswerQuality.good,
          ],
        );
        await ai.enable();
        return h.state.readPracticeRecovery('saved');
      }))!;
      addTearDown(h.tearDown);
      addTearDown(ai.controller.dispose);
      final receipts = h.sql.select('SELECT * FROM practice_answer_receipts');
      final events = h.sql.select('SELECT * FROM word_memory_events');
      expect(receipts, hasLength(4));
      final navigator = GlobalKey<NavigatorState>();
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
              home: PracticeSessionPage(
                title: 'Original session',
                words: recovered.words,
                recoveredSession: recovered,
              ),
            ),
          ),
        ),
      );
      Future<void> tap(Finder finder) async {
        if (finder.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            finder,
            200,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await h.tap(tester, finder);
      }

      Future<void> tapText(String text) => tap(find.text(text));

      expect(
        find.text('4 answers · 3 entries · 1 to strengthen'),
        findsOneWidget,
      );
      await tapText('Read a passage with this round’s words');
      expect(find.text('Answered this round · 3 words'), findsOneWidget);
      final homographs = find.widgetWithText(ListTile, 'alpha');
      expect(homographs, findsNWidgets(2));
      for (final label in ['Original book', 'River book']) {
        await tap(
          find.ancestor(of: find.textContaining(label), matching: homographs),
        );
      }
      await tap(find.widgetWithText(ListTile, 'beta'));
      await tapText('Next · 3 words selected');
      await tapText('Generate this passage');
      expect(requests, isEmpty);
      expect(find.text('Review this generation request'), findsOneWidget);
      await tap(
        find.widgetWithText(FilledButton, 'Generate this passage').last,
      );
      expect(requests, hasLength(1));
      expect(requests.single, {
        'version': 1,
        'language': 'en',
        'translationLanguage': 'en',
        'genre': 'story',
        'level': 'basic',
        'length': 'brief',
        'targets': [
          {'id': 0, 'word': 'alpha', 'meaning': 'first'},
          {'id': 1, 'word': 'alpha', 'meaning': 'river edge'},
          {'id': 2, 'word': 'beta', 'meaning': 'second'},
        ],
      });
      await tapText('Save to my library');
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
      await tapText('Context check');
      await tapText('Target words');
      await tap(find.widgetWithText(ListTile, 'alpha').last);
      expect(find.text('river edge', findRichText: true), findsOneWidget);
      await tapText('Mark as unfamiliar');
      final preparations = h.state.preparationIds.length;
      await tapText('Practice marked words');
      expect(find.text('Practice preview · 1 words'), findsOneWidget);
      late Future<void> importing;
      await tester.runAsync(() async {
        final input = File('${h.temp.path}/reading-import.csv');
        await input.writeAsString('word,meaning\ndelta,letter\n');
        importing = h.state.importWordbookFile(input.path, 'Other import');
      });
      expect(h.state.wordbookImportActive, isTrue);
      try {
        await tapText('Open practice');
        expect(h.state.preparationIds, hasLength(preparations));
      } finally {
        await tester.runAsync(() async {
          importGate.complete();
          await importing;
        });
      }
      expect(
        h.state.wordbooks.any((book) => book.name == 'Other import'),
        isTrue,
      );
      await tapText('Practice marked words');
      await tapText('Open practice');
      final page = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(page.words.single.wordbookId, otherBook.id);
      expect(page.words.single.stableIdentityKey, queue[2].stableIdentityKey);
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), receipts);
      expect(h.sql.select('SELECT * FROM word_memory_events'), events);
      await h.drive(tester, () => navigator.currentState!.pop());
      final afterReplay = h.state.preparationIds.length;
      await tapText('Practice marked words');
      expect(find.text('Practice preview · 1 words'), findsOneWidget);
      await h.drive(tester, () => h.state.deleteWordbook(otherBook));
      await tapText('Open practice');
      expect(h.state.preparationIds, hasLength(afterReplay));
      expect(
        h.database.getWordbooks().map((book) => book.id),
        isNot(contains(otherBook.id)),
      );
      await tapText('Practice marked words');
      expect(find.text('Practice preview · 0 words'), findsOneWidget);
      await tapText('Cancel');
      await tap(find.widgetWithText(ListTile, 'alpha').last);
      expect(find.text('river edge', findRichText: true), findsOneWidget);
      expect(find.text('River book', findRichText: true), findsOneWidget);
      expect(requests, hasLength(1));
      await h.disposeUi(tester);
    },
  );

  testWidgets(
    'restored draft can change words and meanings without losing its preview',
    (tester) async {
      final h = PracticeRecoveryHarness();
      final preview = material();
      late StudySenseSnapshot financialMeaning;
      await tester.runAsync(() async {
        FlutterSecureStorage.setMockInitialValues({});
        await AppI18nCatalog.loadFromAssets();
        await h.setUp();
        addTearDown(h.tearDown);
        await h.database.importWordbook(
          sourcePath: 'custom:reading-edit',
          name: 'Current book',
          entries: const [
            WordEntryPayload(
              word: 'bank',
              fields: [
                WordFieldItem(
                  key: 'meaning',
                  label: 'Meaning',
                  value: ['financial institution', 'land beside a river'],
                ),
              ],
            ),
            WordEntryPayload(word: 'gamma', primaryGloss: 'third', fields: []),
          ],
        );
        await h.state.init();
        h.state.setUiLanguage('en');
        final book = h.state.wordbooks.singleWhere(
          (book) => book.path == 'custom:reading-edit',
        );
        await h.state.selectWordbook(book);
        final choices = h.state.studySensesForEntry(
          h.database
              .getWords(book.id)
              .firstWhere((entry) => entry.word == 'bank'),
        );
        expect(choices, hasLength(2));
        financialMeaning = choices.first;
        h.database.readingLibrary.saveDraft(
          ReadingDraft(
            targets: [
              choices.first,
              h.state.studySensesForEntry(h.words.last).single,
            ],
            genre: ReadingGenre.practical,
            level: ReadingLevel.advanced,
            length: ReadingLength.standard,
            topic: 'Choosing a stop',
            preview: preview,
          ).encode(),
        );
      });
      await h.mount(tester, const ReadingLibraryPage());
      final store = h.database.readingLibrary;
      Future<void> tap(Finder finder, {double scrollDelta = 220}) async {
        if (finder.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            finder,
            scrollDelta,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await h.tap(tester, finder);
      }

      Future<void> menu(String word, String action) async {
        await tap(
          find.descendant(
            of: find.widgetWithText(ListTile, word),
            matching: find.byWidgetPredicate(
              (widget) => widget is PopupMenuButton,
            ),
          ),
        );
        await tap(find.text(action));
      }

      await tap(find.text('Continue editing the draft'));
      await menu('bank', 'Choose a meaning');
      await tap(find.text('land beside a river'));
      expect(ReadingDraft.decode(store.draft()!).targets.first.senseIndex, 1);
      final edited = store.draft();
      await tap(find.text('Edit selected words'), scrollDelta: -220);
      await tap(find.widgetWithText(ListTile, 'gamma'));
      expect(find.text('Apply · 3 words selected'), findsOneWidget);
      await h.drive(tester, () {
        Navigator.of(
          tester.element(find.text('Choose words for the passage')),
        ).pop();
      });
      expect(store.draft(), edited);

      await tap(find.text('Edit selected words'), scrollDelta: -220);
      await tap(find.widgetWithText(ListTile, 'gamma'));
      await tap(find.text('Apply · 3 words selected'));
      await menu('beta', 'Delete');
      await menu('gamma', 'Move up');
      final restored = ReadingDraft.decode(store.draft()!);
      expect(restored.targets.map((target) => (target.word, target.meaning)), [
        ('gamma', 'third'),
        ('bank', 'land beside a river'),
      ]);
      expect(restored.topic, 'Choosing a stop');
      expect(restored.genre, ReadingGenre.practical);
      expect(restored.level, ReadingLevel.advanced);
      expect(restored.length, ReadingLength.standard);
      expect(restored.preview?.encode(), preview.encode());
      expect(store.list(), isEmpty);
      await tap(find.text('Open the reader'));
      expect(find.text(preview.title), findsOneWidget);
      final version = store.loadDraft()!.version;
      await h.drive(tester, () async {
        Navigator.of(
          tester.element(find.byType(ReadingReaderPage)),
        ).popUntil((route) => route.isFirst);
        store.saveDraft(
          restored
              .copyWith(
                targets: [...restored.targets, financialMeaning],
                preview: restored.preview,
              )
              .encode(),
          previous: version,
        );
      });
      await tap(find.text('Continue editing the draft'));
      await tap(find.text('Edit selected words'), scrollDelta: -220);
      await tap(find.text('Apply · 3 words selected'));
      expect(
        ReadingDraft.decode(
          store.draft()!,
        ).targets.map((target) => target.meaning),
        ['third', 'land beside a river', 'financial institution'],
      );
      await h.disposeUi(tester);
    },
  );
}

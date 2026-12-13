import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/repositories/reading_library_store.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_archive.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_drafts_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';

import 'test_support/practice_recovery_harness.dart';

const _passageTitle = 'The first reading preview';
const _target = StudySenseSnapshot(
  wordbookId: 1,
  identity: 'original-alpha',
  senseIndex: 0,
  word: 'alpha',
  meaning: 'first',
  language: 'en',
  sourceName: 'Original book',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppI18nCatalog.loadFromAssets);

  test(
    'migrates the singleton byte for byte and rejects a stale revision',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      ReadingLibraryStore.createSchema(db);
      final store = ReadingLibraryStore(db);
      final material = _material(_target);
      store.save(
        material,
        progress: ReadingProgress(status: ReadingStatus.finished),
      );
      final existing = store.load(material.id)!;
      final payload = ReadingDraft(
        targets: [_target],
        preview: material,
        topic: 'original',
      ).encode();
      db.execute('''
      DROP TABLE ${ReadingLibraryStore.draftTable};
      CREATE TABLE ${ReadingLibraryStore.draftTable} (
        singleton INTEGER PRIMARY KEY CHECK(singleton=1),
        payload TEXT NOT NULL
      );
    ''');
      db.execute('INSERT INTO ${ReadingLibraryStore.draftTable} VALUES(1,?)', [
        payload,
      ]);
      ReadingLibraryStore.createSchema(db);
      final migrated = store.loadDraft()!;
      expect(migrated.payload, payload);
      expect(migrated.version.revision, 1);
      expect(ReadingMaterial.idPattern.hasMatch(migrated.version.id), isTrue);
      ReadingLibraryStore.createSchema(db);
      expect(store.loadDraft(), migrated);

      final another = store.saveDraft(
        ReadingDraft(targets: const [], topic: 'new selection').encode(),
      );
      expect(another.id, isNot(migrated.version.id));
      final original = ReadingDraft.decode(migrated.payload);
      final revised = original
          .copyWith(topic: 'edit', preview: original.preview)
          .encode();
      final edited = store.saveDraft(revised, previous: migrated.version);
      expect(edited, (id: migrated.version.id, revision: 2));
      expect(store.saveDraft(revised, previous: edited), edited);
      expect(
        () => store.saveDraft(payload, previous: migrated.version),
        throwsA(isA<ReadingDraftConflict>()),
      );
      expect(
        () => store.deleteDraft(migrated.version),
        throwsA(isA<ReadingDraftConflict>()),
      );
      expect(store.loadDraft()?.payload, revised);
      expect(store.loadDraft(id: another.id)?.version, another);
      final first = store.listDrafts(offset: 0, limit: 1).single;
      expect(first.version, edited);
      expect(first.title, _passageTitle);
      expect(first.sourceName, 'Original book');
      expect(first.words, ['alpha']);
      expect(first.targetCount, 1);
      expect(store.listDrafts(offset: 1, limit: 1).single.version, another);
      expect(
        store.load(material.id)!.material.encode(),
        existing.material.encode(),
      );
      expect(
        store.load(material.id)!.progress.encode(),
        existing.progress.encode(),
      );
      final portable = await ReadingArchive.previewStream(
        Stream.value(ReadingArchive.encode(store)),
      );
      expect(portable!.single.material.encode(), existing.material.encode());
      expect(store.draftCount, 2);
    },
  );

  test(
    'candidate promotion rolls back on a stale draft and reuses a duplicate',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      ReadingLibraryStore.createSchema(db);
      final store = ReadingLibraryStore(db);
      final current = _material(_target);
      final next = _material(
        _target,
        id: 'a26c3cec-6584-4a9f-a202-b4ca4c92ed13',
        title: 'A revised reading preview',
      );
      final requestKey = 'a' * 64;
      final staged = ReadingDraft(
        targets: [_target],
        preview: current,
      ).stagePreview(next, requestKey);
      final version = store.saveDraft(staged.encode());
      final revised = staged.copyWith(topic: 'new setting');
      final edited = store.saveDraft(revised.encode(), previous: version);
      expect(
        () => store.saveDraftCandidate(staged, previous: version),
        throwsA(isA<ReadingDraftConflict>()),
      );
      expect(store.list(), isEmpty);
      expect(store.loadDraft(), (version: edited, payload: revised.encode()));
      expect(
        db.select('SELECT * FROM ${ReadingLibraryStore.indexTable}'),
        isEmpty,
      );

      final existingId = '83c0d9d8-d295-4b4d-a280-0a8c3b6831c7';
      final existing = next.withId(existingId);
      store.save(
        existing,
        progress: ReadingProgress(
          status: ReadingStatus.finished,
          unfamiliar: [0],
          openedAt: 5,
        ),
      );
      store.rename(
        existingId,
        'Renamed saved reading',
        expectedDigest: existing.digest,
      );
      final result = store.saveDraftCandidate(
        revised,
        previous: edited,
        opened: ReadingProgress(status: ReadingStatus.reading, openedAt: 10),
      );
      final persisted = ReadingDraft.decode(store.draft()!);
      expect(result.version, (id: version.id, revision: 3));
      expect(persisted.preview!.id, existingId);
      expect(persisted.previewRequestKey, requestKey);
      expect(persisted.candidate, isNull);
      expect(persisted.topic, 'new setting');
      expect(result.reading.title, 'Renamed saved reading');
      expect(result.reading.progress.status, ReadingStatus.finished);
      expect(result.reading.progress.unfamiliar, {0});
      expect(result.reading.progress.openedAt, 10);
      expect(store.list().single.id, existingId);
      expect(
        db
            .select('SELECT material_id FROM ${ReadingLibraryStore.indexTable}')
            .single['material_id'],
        existingId,
      );
    },
  );

  testWidgets('creating another draft keeps the earlier reading preview', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final h = PracticeRecoveryHarness();
    final old = (await tester.runAsync(() async {
      await h.setUp();
      addTearDown(h.tearDown);
      await h.state.init();
      h.state.setUiLanguage('en');
      await h.state.selectWordbook(
        h.state.wordbooks.singleWhere(
          (book) => book.path == 'custom:recovery-ui',
        ),
      );
      final sense = h.state.studySensesForEntry(h.words.first).single;
      final draft = ReadingDraft(
        targets: [sense],
        translationLanguage: 'zh',
        topic: 'original setting',
        preview: _material(sense),
      );
      final store = h.database.readingLibrary;
      final version = store.saveDraft(draft.encode());
      return store.loadDraft(id: version.id)!;
    }))!;
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await h.mount(tester, const ReadingLibraryPage(), textScale: 1.4);
    final store = h.database.readingLibrary;
    Future<void> tap(Finder finder) async {
      if (finder.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          finder,
          160,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await h.tap(tester, finder);
    }

    Future<void> back() => h.drive(tester, tester.binding.handlePopRoute);

    await tap(find.text('Choose a study word'));
    await tap(find.widgetWithText(ListTile, 'beta'));
    await tap(find.text('Next · 1 words selected'));
    final newest = store.loadDraft()!;
    expect(newest.version.id, isNot(old.version.id));
    expect(ReadingDraft.decode(newest.payload).targets.single.word, 'beta');
    expect(store.loadDraft(id: old.version.id), old);

    final topic = find.byType(TextFormField);
    await tester.ensureVisible(topic);
    await h.drive(tester, () => tester.enterText(topic, 'another setting'));
    final edited = store.loadDraft()!;
    expect(edited.version.id, newest.version.id);
    expect(edited.version.revision, greaterThan(newest.version.revision));
    expect(ReadingDraft.decode(edited.payload).topic, 'another setting');
    await back();
    await tap(find.widgetWithText(TextButton, 'Reading drafts'));
    expect(find.byType(ReadingDraftsPage), findsOneWidget);
    await tap(find.widgetWithText(ListTile, _passageTitle));
    expect(
      tester.widget<TextFormField>(topic).initialValue,
      'original setting',
    );
    final savedDraft = ReadingDraft.decode(old.payload);
    await tap(find.text('Save to my library'));
    expect(
      store.load(savedDraft.preview!.id)!.material.encode(),
      savedDraft.preview!.encode(),
    );
    expect(store.loadDraft(id: old.version.id), old);
    expect(store.loadDraft(id: edited.version.id), edited);

    await back();
    final discard = find.descendant(
      of: find.widgetWithText(ListTile, _passageTitle),
      matching: find.byTooltip('Discard draft'),
    );
    await tap(discard);
    await tap(find.text('Cancel'));
    expect(store.loadDraft(id: old.version.id), old);
    await tap(discard);
    await tap(find.widgetWithText(FilledButton, 'Delete'));
    expect(store.loadDraft(id: old.version.id), isNull);
    expect(store.loadDraft(id: edited.version.id), edited);
    expect(store.load(savedDraft.preview!.id), isNotNull);
    await back();
    expect(find.text('Continue editing the draft'), findsOneWidget);
    await tap(find.byTooltip('Reading drafts'));
    expect(find.byType(ReadingDraftsPage), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'beta'), findsOneWidget);
    await h.disposeUi(tester);
  });
}

ReadingMaterial _material(
  StudySenseSnapshot sense, {
  String id = 'b9dee083-db43-46a0-8c25-4bcf2da979e5',
  String title = _passageTitle,
}) => ReadingMaterial(
  id: id,
  createdAt: DateTime.utc(2026, 12, 2),
  source: ReadingMaterialSource.template,
  title: title,
  language: 'en',
  targets: [sense],
  paragraphs: [
    ReadingParagraph([
      const ReadingSpan('The label starts with '),
      ReadingSpan(sense.word, target: 0),
      const ReadingSpan('.'),
    ]),
  ],
);

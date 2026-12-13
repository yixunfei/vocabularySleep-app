import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/repositories/reading_library_store.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_archive.dart';

import '../integration_test/support/lexicon_runtime_session.dart';
import 'support/lexicon_package_fixture.dart';

const _target = StudySenseSnapshot(
  wordbookId: 5,
  identity: 'fixture:platform',
  senseIndex: 0,
  word: 'platform',
  meaning: 'a place to board a train',
  language: 'en',
);

ReadingMaterial _passage(String title) => ReadingMaterial(
  id: const Uuid().v4(),
  createdAt: DateTime.utc(2026),
  source: ReadingMaterialSource.template,
  title: title,
  language: 'en',
  genre: ReadingGenre.practical,
  targets: const [_target],
  paragraphs: [
    ReadingParagraph(const [
      ReadingSpan('Wait at the '),
      ReadingSpan('platform', target: 0),
      ReadingSpan('.'),
    ]),
    ReadingParagraph(const [ReadingSpan('Check the timetable.')]),
  ],
);

List<StoredReadingDraft> _drafts(ReadingLibraryStore store) => [
  for (final item in store.listDrafts(offset: 0, limit: 30))
    store.loadDraft(id: item.version.id)!,
];

String _draft(String topic) =>
    ReadingDraft(targets: const [_target], topic: topic).encode();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('reading-restore-drafts-');
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'ordinary restores preserve drafts, revisions and staged material',
    () async {
      final db = await AppDatabaseService.createIsolated(
        p.join(root.path, 'db'),
      );
      addTearDown(db.dispose);
      final legacyPath = await db.createSafetyBackup(reason: 'before_reading');
      final legacy = sqlite3.open(legacyPath);
      try {
        legacy.execute('DROP TABLE ${ReadingLibraryStore.indexTable}');
        legacy.execute('DROP TABLE ${ReadingLibraryStore.table}');
        legacy.execute('DROP TABLE ${ReadingLibraryStore.draftTable}');
      } finally {
        legacy.dispose();
      }
      final store = db.readingLibrary;
      final original = _passage('Station notice');
      final revision = _passage('Revised station notice');
      store.save(original, progress: ReadingProgress(paragraph: 1));
      final first = store.saveDraft(_draft('Station'));
      final second = store.saveDraft(_draft('Library'));
      final staged = ReadingDraft(
        targets: const [_target],
        preview: original,
      ).stagePreview(revision, 'a' * 64);
      final edited = store.saveDraft(staged.encode(), previous: first);
      final before = _drafts(store);
      expect(before.map((row) => row.version), [edited, second]);
      final fullPath = await db.createSafetyBackup(reason: 'current_reading');
      final exported = sqlite3.open(fullPath, mode: OpenMode.readOnly);
      try {
        expect(ReadingLibraryStore(exported).draftCount, 0);
      } finally {
        exported.dispose();
      }

      for (final path in [legacyPath, fullPath, legacyPath]) {
        await db.restoreSafetyBackup(path);
        final active = db.readingLibrary;
        expect(_drafts(active), before);
        expect(active.list().single.id, original.id);
        expect(active.load(original.id)!.progress.paragraph, 1);
        final reopened = ReadingDraft.decode(
          active.loadDraft(id: edited.id)!.payload,
        );
        expect(reopened.preview!.encode(), original.encode());
        expect(reopened.candidate!.material.encode(), revision.encode());
      }
    },
  );

  test(
    'portable selection rejects an edited draft until a fresh preview',
    () async {
      await File(
        p.join(root.path, '.practice-process-test'),
      ).writeAsString('test');
      final seed = await LexiconPackageFixture.create(
        p.join(root.path, 'seed'),
      );
      var session = await LexiconRuntimeSession.open(
        root.path,
        packagePath: seed.root.path,
      );
      addTearDown(() => session.close());
      final output = await Directory(p.join(root.path, 'output')).create();
      final backup = await session.catalog.backupApplication(output.path);
      final store = session.database.readingLibrary;
      final first = store.saveDraft(_draft('First edit'));
      final other = store.saveDraft(_draft('Earlier draft'));
      final runtime = session.runtimeSelection;
      final stale = await runtime.prepare(backup.directory);
      final request = const Uuid().v4();
      late final ReadingDraftRevision edited;
      await expectLater(
        runtime.confirm(
          stale,
          request,
          beforeCommit: () async {
            edited = store.saveDraft(_draft('Latest text'), previous: first);
          },
        ),
        throwsStateError,
      );
      expect(runtime.current.generation, 1);
      final expected = _drafts(store);
      expect(expected.map((row) => row.version), [edited, other]);
      await runtime.discardPreview(stale);
      await runtime.discardPreview(stale);
      expect(Directory(stale.directory).existsSync(), isFalse);
      final leaving = await runtime.prepare(backup.directory);
      await expectLater(
        runtime.confirm(
          leaving,
          request,
          beforeCommit: () => runtime.discardPreview(leaving),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(runtime.current.generation, 1);
      final fresh = await runtime.prepare(backup.directory);
      expect(fresh.currentReadingDigest, isNot(stale.currentReadingDigest));
      expect(await runtime.confirm(fresh, request), 2);
      await runtime.discardPreview(fresh);
      expect(await runtime.confirm(fresh, request), 2);
      await session.close();
      session = await LexiconRuntimeSession.open(root.path);
      expect(
        session.database.dbPath,
        p.join(fresh.directory, 'application.sqlite'),
      );
      expect(_drafts(session.database.readingLibrary), expected);
      final next = await runtime.prepare(backup.directory);
      expect(await runtime.confirm(next, const Uuid().v4()), 3);
      await runtime.discardPreview(fresh);
      expect(Directory(fresh.directory).existsSync(), isTrue);
    },
  );

  test(
    'copies legacy slot bytes and rolls back when carrying a draft fails',
    () {
      final current = sqlite3.openInMemory();
      final candidate = sqlite3.openInMemory();
      addTearDown(current.dispose);
      addTearDown(candidate.dispose);
      final local = _passage('Local material');
      ReadingLibraryStore.createSchema(current);
      ReadingLibraryStore(current).save(local);
      current.execute('DROP TABLE ${ReadingLibraryStore.draftTable}');
      current.execute(
        'CREATE TABLE ${ReadingLibraryStore.draftTable} '
        '(singleton INTEGER PRIMARY KEY, payload TEXT NOT NULL)',
      );
      const oldDraft = '  old draft payload  ';
      current.execute(
        'INSERT INTO ${ReadingLibraryStore.draftTable} VALUES (1,?)',
        [oldDraft],
      );
      final imported = _passage('Imported material');
      ReadingLibraryStore.createSchema(candidate);
      final staged = ReadingLibraryStore(candidate);
      staged.save(imported);
      final incomingDraft = staged.saveDraft(_draft('Backup draft'));
      candidate.execute('''
      CREATE TRIGGER reject_draft BEFORE INSERT ON ${ReadingLibraryStore.draftTable}
      BEGIN SELECT RAISE(ABORT, 'draft write refused'); END
    ''');
      expect(
        () => ReadingArchive.mergeRestoredDatabase(candidate, current),
        throwsFormatException,
      );
      expect(staged.list().single.id, imported.id);
      expect(staged.list(query: 'platform').single.id, imported.id);
      expect(
        staged.loadDraft(id: incomingDraft.id)?.payload,
        _draft('Backup draft'),
      );
      candidate.execute('DROP TRIGGER reject_draft');

      final digest = ReadingArchive.restoreSourceDigest(current);
      expect(ReadingArchive.mergeRestoredDatabase(candidate, current), (
        readings: 2,
        sourceDigest: digest,
      ));
      expect(staged.loadDraft()!.version.revision, 1);
      expect(staged.loadDraft()!.payload, oldDraft);
      expect(staged.loadDraft(id: incomingDraft.id), isNull);
      expect(
        staged.list(query: 'platform').map((row) => row.id),
        unorderedEquals([imported.id, local.id]),
      );
    },
  );
}

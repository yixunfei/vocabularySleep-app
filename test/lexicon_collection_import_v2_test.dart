import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_collection_import_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_wordbook_export_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';

import 'support/lexicon_update_fixture.dart';
import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness target;
  late AppDatabaseService source;
  late LexiconApplicationCatalogV2 catalog;
  late Directory output;
  late int sourceBook;

  setUp(() async {
    target = PinnedPracticeUiHarness();
    await target.setUp();
    final root = await Directory(p.join(target.temp.path, 'origin')).create();
    source = await AppDatabaseService.createIsolated(
      p.join(root.path, 'app.sqlite'),
    );
    catalog = await LexiconApplicationCatalogV2.open(
      source,
      p.join(root.path, 'content'),
    );
    output = await Directory(p.join(root.path, 'export')).create();
  });

  tearDown(() async {
    await catalog.close();
    source.dispose();
    await target.tearDown();
  });

  Future<LexiconWordbookExportV2> export(
    String kind, {
    bool retire = false,
  }) async {
    sourceBook = await catalog.installNewBook(
      target.fixture.root.path,
      name: 'Origin',
      glossLanguage: 'zh',
    );
    final collection = source.getSpecialWordbook(kind)!.id;
    final words = source.getWordsLite(sourceBook);
    for (final word in words) {
      source.upsertWord(collection, word.toPayload());
    }
    final draft = await catalog.loadEditDraft(words.first);
    await catalog.saveOverlay(
      summary: words.first,
      expectedContentRevision: draft.upstream.revision,
      expectedOverlayVersion: 0,
      operations: [
        LexiconOverlayOp.set(['lemma'], 'exported edit'),
      ],
      eventId: const Uuid().v4(),
    );
    if (retire) {
      final next = await createLexiconUpdateFixture(
        p.join(target.temp.path, 'next'),
        target.fixture,
        [3, 1, 4],
      );
      for (final (store, id) in [
        (catalog, sourceBook),
        (target.catalog, target.words.first.wordbookId),
      ]) {
        await store.updateBook(
          next.root.path,
          wordbookId: id,
          expectedGeneration: 1,
          requestId: const Uuid().v4(),
        );
      }
    }
    return catalog.exportWordbookContent(collection, output.path);
  }

  for (final kind in ['favorites', 'task']) {
    test(
      '$kind round trip keeps target study IDs and edits, including retired duplicates',
      () async {
        final artifact = await export(kind, retire: true);
        final book = target.database.getSpecialWordbook(kind)!.id;
        final first = target.words.first;
        target.database.upsertWord(book, first.toPayload());
        expect(
          source.getWordsLite(sourceBook).first.entryUid,
          isNot(first.entryUid),
        );
        final mutations = target.sql.select('SELECT * FROM v2_mutations');
        final preview = await target.catalog.importCollection(
          book,
          artifact.directory,
        );
        expect((preview.added, preview.existing), (2, 1));
        expect(target.database.getWordsLite(book), hasLength(1));
        final result = await target.catalog.importCollection(
          book,
          artifact.directory,
          confirmedPreview: preview,
        );
        expect(result.added, 2);
        expect(
          target.database.getWordsLite(book).map((word) => word.entryUid),
          unorderedEquals(target.words.map((word) => word.entryUid)),
        );
        expect(target.sql.select('SELECT * FROM v2_mutations'), mutations);
        final repeat = await target.catalog.importCollection(
          book,
          artifact.directory,
          confirmedPreview: preview,
        );
        expect(repeat.added, 0);
        expect(target.database.getSpecialWordbook(kind)!.wordCount, 3);
      },
    );
  }

  test(
    'wrong target, missing package and damaged payload leave membership untouched',
    () async {
      final artifact = await export('task');
      final favorites = target.database.getSpecialWordbook('favorites')!.id;
      final task = target.database.getSpecialWordbook('task')!.id;
      await expectLater(
        target.catalog.importCollection(favorites, artifact.directory),
        throwsA(
          isA<LexiconCollectionImportException>().having(
            (error) => error.problem,
            'problem',
            LexiconCollectionImportProblem.wrongCollection,
          ),
        ),
      );
      final versions = Directory(
        p.join(target.catalog.installer.root, 'versions'),
      );
      final original = versions.listSync().whereType<Directory>().single;
      final removed = await original.rename(
        p.join(target.temp.path, 'offline'),
      );
      await expectLater(
        target.catalog.importCollection(task, artifact.directory),
        throwsA(
          isA<LexiconCollectionImportException>().having(
            (error) => error.problem,
            'problem',
            LexiconCollectionImportProblem.package,
          ),
        ),
      );
      await removed.rename(original.path);
      final preview = await target.catalog.importCollection(
        task,
        artifact.directory,
      );
      final payload = File(p.join(artifact.directory, 'items.jsonl'));
      await payload.writeAsString(' ', mode: FileMode.append);
      await expectLater(
        target.catalog.importCollection(
          task,
          artifact.directory,
          confirmedPreview: preview,
        ),
        throwsA(isA<LexiconCollectionImportException>()),
      );
      expect(target.database.getWordsLite(task), isEmpty);
    },
  );

  test('failed insertion is atomic, the preview can be retried', () async {
    final artifact = await export('task');
    final book = target.database.getSpecialWordbook('task')!.id;
    final preview = await target.catalog.importCollection(
      book,
      artifact.directory,
    );
    target.sql.execute('''
      CREATE TRIGGER deny_collection BEFORE INSERT ON v2_collection_members
      WHEN NEW.word_id=${target.words[1].id}
      BEGIN SELECT RAISE(ABORT,'injected write failure'); END
    ''');
    await expectLater(
      target.catalog.importCollection(
        book,
        artifact.directory,
        confirmedPreview: preview,
      ),
      throwsA(anything),
    );
    expect(target.database.getWordsLite(book), isEmpty);
    expect(target.database.getSpecialWordbook('task')!.wordCount, 0);
    target.sql.execute('DROP TRIGGER deny_collection');
    expect(
      (await target.catalog.importCollection(
        book,
        artifact.directory,
        confirmedPreview: preview,
      )).added,
      3,
    );
  });

  test(
    'a retained source package cannot substitute for a changed target binding',
    () async {
      final artifact = await export('task');
      final next = await createLexiconUpdateFixture(
        p.join(target.temp.path, 'target-next'),
        target.fixture,
        [3, 1, 4],
      );
      await target.catalog.updateBook(
        next.root.path,
        wordbookId: target.words.first.wordbookId,
        expectedGeneration: 1,
        requestId: const Uuid().v4(),
      );
      final book = target.database.getSpecialWordbook('task')!.id;
      await expectLater(
        target.catalog.importCollection(book, artifact.directory),
        throwsA(
          isA<LexiconCollectionImportException>().having(
            (error) => error.problem,
            'problem',
            LexiconCollectionImportProblem.member,
          ),
        ),
      );
      expect(target.database.getWordsLite(book), isEmpty);
    },
  );
}

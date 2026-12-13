import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_wordbook_export_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_wordbook_export_v2.dart';
import 'support/lexicon_package_fixture.dart';
import 'support/lexicon_update_fixture.dart';
import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  late Directory output;
  late int task;
  setUp(() async {
    h = PinnedPracticeUiHarness();
    await h.setUp();
    output = await Directory(p.join(h.temp.path, 'export')).create();
    task = h.database.getSpecialWordbook('task')!.id;
  });
  tearDown(() => h.tearDown());
  void add([List<WordEntry>? words]) {
    for (final word in words ?? h.words) {
      h.database.upsertWord(task, word.toPayload());
    }
  }

  Future<List<Map>> lines(String dir, String name) async => [
    for (final line in await File(p.join(dir, name)).readAsLines())
      jsonDecode(line) as Map,
  ];
  Future<Map> manifest(String dir) async =>
      jsonDecode(await File(p.join(dir, 'manifest.json')).readAsString())
          as Map;
  Future<void> verifyHash(String dir, Map metadata) async {
    final bytes = await File(
      p.join(dir, metadata['path'] as String),
    ).readAsBytes();
    expect(metadata['bytes'], bytes.length);
    expect(metadata['sha256'], sha256.convert(bytes).toString());
  }

  Future<void> update(LexiconPackageFixture fixture) async {
    await h.catalog.updateBook(
      fixture.root.path,
      wordbookId: h.words.first.wordbookId,
      expectedGeneration: 1,
      requestId: const Uuid().v4(),
    );
  }

  Future<void> edit(String lemma) async {
    final draft = await h.catalog.loadEditDraft(h.words.first);
    await h.catalog.saveOverlay(
      summary: h.words.first,
      expectedContentRevision: draft.upstream.revision,
      expectedOverlayVersion: draft.overlayVersion,
      operations: [
        ...draft.operations,
        LexiconOverlayOp.set(['lemma'], lemma),
        LexiconOverlayOp.set(
          ['examples'],
          {
            'unknown': [null, false, 0, 9007199254740993],
          },
        ),
      ],
      eventId: lemma,
    );
  }

  Future<WordEntry> otherBook() async {
    final fixture = await LexiconPackageFixture.create(
      p.join(h.temp.path, 'other'),
    );
    const id = '55555555-5555-4555-8555-555555555555';
    fixture.manifest['book']['book_id'] = id;
    fixture.items.single['book_id'] = id;
    final db = sqlite3.open(p.join(fixture.root.path, 'content.sqlite'));
    db.execute('UPDATE books SET book_id=?,detail=?', [
      id,
      jsonEncode(fixture.manifest['book']),
    ]);
    db.execute('UPDATE book_items SET book_id=?', [id]);
    db.dispose();
    await fixture.writeShard('items', fixture.items);
    await fixture.resignDatabase();
    final book = await h.catalog.installNewBook(
      fixture.root.path,
      name: 'Other source',
      glossLanguage: 'zh',
    );
    return h.database.getWordsLite(book).single;
  }

  test(
    'cross-book duplicate entries retain independent overlays and retired package provenance',
    () async {
      final other = await otherBook();
      add([...h.words, other]);
      await edit('personal');
      final old = h.catalog.installer.active(LexiconPackageFixture.bookId)!;
      await update(
        await createLexiconUpdateFixture(
          p.join(h.temp.path, 'next'),
          h.fixture,
          [3, 1, 4],
        ),
      );
      final result = await h.catalog.exportWordbookContent(task, output.path);
      final records = await lines(result.directory, 'items.jsonl');
      final packages = await lines(result.directory, 'packages.jsonl');
      final m = await manifest(result.directory);
      expect(records.map((r) => r['ordinal']), [1, 2, 3, 4]);
      records.sort(
        (a, b) => (a['study']['local_id'] as int).compareTo(
          b['study']['local_id'] as int,
        ),
      );
      expect(records, hasLength(4));
      expect(packages, hasLength(3));
      expect(records.map((r) => r['study']['study_id']).toSet(), hasLength(4));
      expect(records.map((r) => r['entry']['entry_id']).toSet(), hasLength(1));
      expect(records.map((r) => r['entry']['lemma']), [
        'personal',
        'beta',
        'gamma',
        'gift',
      ]);
      expect(records.map((r) => r['source_ordinal']), [2, 2, 1, 1]);
      expect(records[1]['source_retired'], true);
      expect(records[1]['source_package']['package_id'], old.packageId);
      expect(records[1]['upstream'], h.fixture.entries.single);
      expect(records[0]['entry']['examples'], {
        'unknown': [null, false, 0, 9007199254740993],
      });
      for (final record in records) {
        expect(
          packages.where(
            (v) =>
                v['book_id'] == record['source_package']['book_id'] &&
                v['package_id'] == record['source_package']['package_id'],
          ),
          hasLength(1),
        );
        expect(record['study']['local_id'], isNotNull);
        expect(record['source_ref'], isNotEmpty);
      }
      expect(m['format'], 'lexicon.collection-export.v2');
      expect(m['release_allowed'], false);
      expect(m['includes']['learning_history'], false);
      expect(m['source_packages']['records'], 3);
      await verifyHash(result.directory, m['payload'] as Map);
      await verifyHash(result.directory, m['source_packages'] as Map);
      expect(output.listSync(), hasLength(1));
    },
  );

  test(
    'membership, overlays and package update share one read snapshot',
    () async {
      add(h.words.take(2).toList());
      final next = await createLexiconUpdateFixture(
        p.join(h.temp.path, 'next'),
        h.fixture,
        [3, 1, 4],
      );
      var changed = false;
      final result = await exportLexiconWordbookV2(
        databasePath: h.database.dbPath,
        contentRoot: h.catalog.installer.root,
        wordbookId: task,
        outputRoot: output.path,
        onProgress: (n) async {
          if (n == 0 && !changed) {
            changed = true;
            h.sql.execute(
              'DELETE FROM v2_collection_members WHERE collection_wordbook_id=? AND word_id=?',
              [task, h.words[1].id],
            );
            add([h.words[2]]);
            await edit('later');
            await update(next);
          }
        },
      );
      final records = await lines(result.directory, 'items.jsonl');
      expect(records.map((r) => r['entry']['lemma']), ['alpha', 'beta']);
      expect(records.map((r) => r['source_retired']), [false, false]);
      expect(await lines(result.directory, 'packages.jsonl'), hasLength(1));
      final after = await h.catalog.exportWordbookContent(task, output.path);
      expect(
        (await lines(
          after.directory,
          'items.jsonl',
        )).map((r) => r['entry']['lemma']),
        ['later', 'gamma'],
      );
    },
  );

  test(
    'empty collection exports explicit membership and empty checked payloads',
    () async {
      expect(h.catalog.canExportWordbookContent(task), true);
      final result = await h.catalog.exportWordbookContent(task, output.path);
      final m = await manifest(result.directory);
      expect(result.itemCount, 0);
      expect(await lines(result.directory, 'items.jsonl'), isEmpty);
      expect(await lines(result.directory, 'packages.jsonl'), isEmpty);
      expect(m['includes']['reference_membership'], true);
      expect(m['source_packages']['records'], 0);
      await verifyHash(result.directory, m['payload'] as Map);
      await verifyHash(result.directory, m['source_packages'] as Map);
    },
  );

  test(
    'legacy copied rows are rejected rather than partially exported',
    () async {
      add();
      h.database.upsertWord(
        task,
        const WordEntryPayload(word: 'legacy', fields: []),
      );
      await expectLater(
        h.catalog.exportWordbookContent(task, output.path),
        throwsA(isA<LexiconCollectionReconciliationRequired>()),
      );
      expect(output.listSync(), isEmpty);
    },
  );

  test(
    'unknown collection version and broken binding both fail closed',
    () async {
      add();
      h.sql.execute('UPDATE v2_collection_meta SET version=999');
      await expectLater(
        h.catalog.exportWordbookContent(task, output.path),
        throwsStateError,
      );
      h.sql.execute('UPDATE v2_collection_meta SET version=1');
      h.sql.execute('PRAGMA foreign_keys=OFF');
      h.sql.execute(
        'UPDATE v2_collection_members SET study_id=? WHERE word_id=?',
        [const Uuid().v4(), h.words.first.id],
      );
      h.sql.execute('PRAGMA foreign_keys=ON');
      await expectLater(
        h.catalog.exportWordbookContent(task, output.path),
        throwsStateError,
      );
      expect(output.listSync(), isEmpty);
    },
  );

  test(
    'missing retained package fails atomically and preserves caller files',
    () async {
      add();
      await update(
        await createLexiconUpdateFixture(
          p.join(h.temp.path, 'next'),
          h.fixture,
          [3, 1, 4],
        ),
      );
      final oldPackage =
          h.sql.select(
                'SELECT package_id FROM v2_app_word_refs WHERE word_id=?',
                [h.words[1].id],
              ).single['package_id']
              as String;
      final file = File(
        p.join(
          h.catalog.installer.root,
          'versions',
          LexiconPackageFixture.bookId,
          oldPackage,
          'content.sqlite',
        ),
      );
      final held = await file.rename('${file.path}.held');
      await File(p.join(output.path, 'keep')).writeAsString('keep');
      try {
        await expectLater(
          h.catalog.exportWordbookContent(task, output.path),
          throwsFormatException,
        );
      } finally {
        await held.rename(file.path);
      }
      expect(output.listSync().map((e) => p.basename(e.path)), ['keep']);
    },
  );

  test(
    'failure before publication removes only this temporary artifact',
    () async {
      add();
      await File(p.join(output.path, 'keep')).writeAsString('keep');
      await expectLater(
        exportLexiconWordbookV2(
          databasePath: h.database.dbPath,
          contentRoot: h.catalog.installer.root,
          wordbookId: task,
          outputRoot: output.path,
          onProgress: (n) async {
            if (n == 3) throw StateError('publish fault');
          },
        ),
        throwsStateError,
      );
      expect(output.listSync().map((e) => p.basename(e.path)), ['keep']);
      expect(
        (await h.catalog.exportWordbookContent(task, output.path)).itemCount,
        3,
      );
    },
  );

  test(
    'collection streaming crosses progress boundaries with one package manifest',
    () async {
      final large = PinnedPracticeUiHarness(itemCount: 205);
      await large.setUp();
      try {
        final book = large.database.getSpecialWordbook('favorites')!.id;
        for (final word in large.database.getWordsLite(
          large.words.first.wordbookId,
          limit: 300,
        )) {
          large.database.upsertWord(book, word.toPayload());
        }
        final progress = <int>[];
        final result = await exportLexiconWordbookV2(
          databasePath: large.database.dbPath,
          contentRoot: large.catalog.installer.root,
          wordbookId: book,
          outputRoot: output.path,
          onProgress: (n) async {
            progress.add(n);
          },
        );
        expect(progress, [0, 100, 200, 205]);
        expect(result.itemCount, 205);
        expect(await lines(result.directory, 'packages.jsonl'), hasLength(1));
        final records = await lines(result.directory, 'items.jsonl');
        expect(records.last['ordinal'], 205);
        expect(
          records.map((r) => r['study']['study_id']).toSet(),
          hasLength(205),
        );
      } finally {
        await large.tearDown();
      }
    },
  );

  test(
    'catalog close awaits collection export and then rejects new requests',
    () async {
      add();
      final pending = h.catalog.exportWordbookContent(task, output.path);
      await h.catalog.close();
      expect((await pending).itemCount, 3);
      await expectLater(
        h.catalog.exportWordbookContent(task, output.path),
        throwsStateError,
      );
    },
  );
}

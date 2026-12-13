import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/wordbook_page_cursor.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_query_worker.dart';
import 'package:vocabulary_sleep_app/src/services/learning/special_collection_worker.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_collection_worker.dart';

import 'support/lexicon_package_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory root;
  late AppDatabaseService app;
  late LexiconApplicationCatalogV2 catalog;
  late List<WordEntry> sources;
  late int task;
  late int favorites;
  int count(String table) =>
      app.isolatedConnection
              .select('SELECT count(*) AS n FROM $table')
              .single['n']
          as int;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('reference-collections-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => root.path);
    AppLogService.instance.resetForTest();
    app = await AppDatabaseService.createIsolated(
      p.join(root.path, 'app.sqlite'),
    );
    catalog = await LexiconApplicationCatalogV2.open(
      app,
      p.join(root.path, 'content'),
    );
    task = app.getSpecialWordbook('task')!.id;
    favorites = app.getSpecialWordbook('favorites')!.id;
    sources = [];
    for (var index = 0; index < 2; index++) {
      final fixture = await LexiconPackageFixture.create(
        p.join(root.path, 'source$index'),
      );
      // Same canonical entry in two source books, with repeated occurrences in the first.
      final bookId = index == 0
          ? LexiconPackageFixture.bookId
          : '55555555-5555-4555-8555-555555555555';
      fixture.manifest['book']['book_id'] = bookId;
      fixture.items.single['book_id'] = bookId;
      if (index == 0) {
        fixture.items.add({
          ...fixture.items.single,
          'item_id': '44444444-4444-4444-8444-444444444444',
          'ordinal': 2,
        });
      }
      final db = sqlite3.open(p.join(fixture.root.path, 'content.sqlite'));
      db.execute('DELETE FROM book_items');
      db.execute('UPDATE books SET book_id=?,detail=?', [
        bookId,
        jsonEncode(fixture.manifest['book']),
      ]);
      for (final item in fixture.items) {
        db.execute('INSERT INTO book_items VALUES (?,?,?,?,?)', [
          item['item_id'],
          item['book_id'],
          item['entry_id'],
          item['ordinal'],
          jsonEncode(item['source_ref']),
        ]);
      }
      db.dispose();
      fixture.manifest['items'] = fixture.items.length;
      await fixture.writeShard('items', fixture.items);
      await fixture.resignDatabase();
      final book = await catalog.installNewBook(
        fixture.root.path,
        name: 'Fixture $index',
        glossLanguage: 'zh',
      );
      sources.addAll(app.getWordsLite(book));
    }
  });
  tearDown(() async {
    await catalog.close();
    app.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });
  void addAll() {
    for (final word in sources) {
      expect(app.upsertWord(task, word.toPayload()), true);
    }
  }

  List<int?> ids(Iterable<WordEntry> words) =>
      words.map((word) => word.id).toList();
  List<WordEntry> ordered() => [...sources]
    ..sort((a, b) {
      final order = a.sortIndex!.compareTo(b.sortIndex!);
      return order == 0 ? a.id!.compareTo(b.id!) : order;
    });

  test(
    'members preserve cross-book and repeated study identities without content copies',
    () async {
      final beforeFields = count('word_fields');
      addAll();
      expect(app.upsertWord(task, sources.first.toPayload()), false);
      app.upsertWord(favorites, sources.first.toPayload());
      expect(count('words'), 3);
      expect(count('word_fields'), beforeFields);
      expect(count('v2_collection_members'), 4);
      expect(ids(app.getWords(task)), ids(ordered()));
      expect(
        app.getWords(task).map((w) => w.wordbookId).toSet(),
        sources.map((w) => w.wordbookId).toSet(),
      );
      expect(app.getSpecialWordbook('task')!.wordCount, 3);
      final reopened = await AppDatabaseService.openIsolated(app.dbPath);
      try {
        expect(ids(reopened.getWordsLite(task)), ids(ordered()));
        expect(
          reopened.readSmallSpecialCollectionKeys([task])![task],
          sources.map((w) => w.collectionReferenceKey).toSet(),
        );
      } finally {
        reopened.dispose();
      }
    },
  );

  test(
    'list search cursor key readers and workers share collection scope',
    () async {
      addAll();
      final expected = ordered();
      expect(
        ids(app.getWordsLite(task, limit: 2, offset: 1)),
        ids(expected.skip(1)),
      );
      expect(app.countSearchWords(task, query: 'gift', mode: 'word'), 3);
      expect(
        app.findWordIdsByExactText(task, 'gift').toSet(),
        ids(sources).toSet(),
      );
      expect(
        app.getWordHeadwordsByIds(task, ids(sources).cast<int>()),
        List.filled(3, 'gift'),
      );
      expect(
        ids(app.getWordsLiteByIds(task, [sources.last.id!, sources.first.id!])),
        [sources.last.id, sources.first.id],
      );
      expect(
        ids(
          app.getWordsLiteAroundId(
            task,
            wordId: expected[1].id!,
            beforeCount: 1,
            limit: 3,
          )!,
        ),
        ids(expected),
      );
      expect(
        ids(
          app.getWordsLiteAtCursor(
            WordbookPageCursor(
              wordbookId: task,
              sortIndex: expected.first.sortIndex!,
              wordId: expected.first.id!,
              before: false,
            ),
          ),
        ),
        ids(expected.skip(1)),
      );
      final search = await searchWordbookLiteInBackground(
        databasePath: app.dbPath,
        wordbookId: task,
        query: 'gift',
        mode: 'word',
      );
      expect(search.orderedIds, ids(expected));
      expect(ids(search.entries), ids(expected));
      final rows = await loadWordbookLiteEntriesInBackground(
        databasePath: app.dbPath,
        wordbookId: task,
        limit: 3,
      );
      expect(ids(rows), ids(expected));
      final snapshot = await loadWordbookSnapshotInBackground(
        databasePath: app.dbPath,
        wordbookId: task,
        orderedIds: [sources.last.id!, sources.first.id!],
      );
      expect(ids(snapshot), [sources.last.id, sources.first.id]);
      final keys = await readSpecialCollectionsInBackground(
        databasePath: app.dbPath,
        favoriteBookId: favorites,
        taskBookId: task,
      );
      expect(keys.tasks, sources.map((w) => w.collectionReferenceKey).toSet());
      expect(
        app.findWordIdsByCollectionKeys(
          task,
          ids(expected).cast<int>(),
          keys.tasks,
        ),
        ids(expected),
      );
    },
  );

  test('removal and mixed legacy clearing leave source rows intact', () {
    addAll();
    app.upsertWord(
      task,
      const WordEntryPayload(word: 'legacy', fields: [], primaryGloss: 'old'),
    );
    expect(app.getSpecialWordbook('task')!.wordCount, 4);
    app.deleteWordByEntryIdentity(task, sources.first);
    expect(app.getSpecialWordbook('task')!.wordCount, 3);
    expect(count('words'), 4);
    app.deleteWord(task, 'gift');
    expect(app.getWords(task).single.word, 'legacy');
    addAll();
    app.clearWordbook(task);
    expect(app.getWords(task), isEmpty);
    expect(app.getSpecialWordbook('task')!.wordCount, 0);
    expect(count('words'), 3);
    expect(count('v2_study_items'), 3);
  });

  test(
    'fixed collection snapshot survives membership changes with source identities',
    () async {
      addAll();
      final selected = [sources.last, sources.first, sources.last];
      final pin = await catalog.capturePracticeContent(
        wordbookId: task,
        orderedIds: ids(selected).cast<int>(),
      );
      app.clearWordbook(task);
      final words = (await catalog.readPracticeContent(
        pin.id,
        fieldLabel: (key) => key,
      )).map((p) => p.word).toList();
      expect(ids(words), ids(selected));
      expect(words.map((w) => w.wordbookId), selected.map((w) => w.wordbookId));
      expect(
        words.every((w) => w.sourcePayloadJson!.contains('lexicon.ref.v2')),
        true,
      );
      await expectLater(
        catalog.capturePracticeContent(
          wordbookId: task,
          orderedIds: [sources.first.id!],
        ),
        throwsStateError,
      );
      expect(count('v2_practice_content_snapshots'), 1);
    },
  );

  test(
    'unsupported exports and legacy full snapshots fail before partial content escapes',
    () async {
      addAll();
      final books = count('wordbooks');
      expect(() => app.exportWordbook(task, 'copy'), throwsUnsupportedError);
      expect(() => app.buildUserDataExportPayload(), throwsUnsupportedError);
      expect(
        () => app.mergeWordbooks(
          sourceWordbookId: task,
          targetWordbookId: favorites,
          deleteSourceAfterMerge: false,
        ),
        throwsUnsupportedError,
      );
      expect(count('wordbooks'), books);
      await expectLater(
        loadPracticeCollectionSnapshot(
          databasePath: app.dbPath,
          wordbookId: task,
          orderedIds: [sources.first.id!],
        ),
        throwsUnsupportedError,
      );
      expect(
        () => app.upsertWord(
          task,
          sources.first.copyWith(entryUid: 'unknown').toPayload(),
        ),
        throwsStateError,
      );
      expect(
        () => app.deleteWordByEntryIdentity(
          task,
          sources.first.copyWith(id: sources.last.id),
        ),
        throwsStateError,
      );
      expect(count('v2_collection_members'), 3);
    },
  );
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_practice_content_snapshot_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_user_store_v2.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_content_worker_v2.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_engine.dart';

import 'support/lexicon_package_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory root;
  late AppDatabaseService app;
  late LexiconApplicationCatalogV2 catalog;
  late LexiconPackageFixture fixture;
  late List<WordEntry> words;
  late int book;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lexicon-practice-content-');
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
    fixture = await LexiconPackageFixture.create(p.join(root.path, 'source'));
    final entry = fixture.entries.single;
    entry['extensions']['source']['notes'] = {'story': 'original story'};
    entry['revision'] = lexiconContentRevisionV2(entry);
    final second = {
      ...fixture.items.single,
      'item_id': '44444444-4444-4444-8444-444444444444',
      'ordinal': 2,
    };
    fixture.items.add(second);
    final db = sqlite3.open(p.join(fixture.root.path, 'content.sqlite'));
    db.execute('UPDATE entries SET revision=?,detail=?', [
      entry['revision'],
      jsonEncode({
        for (final key in ['senses', 'extensions']) key: entry[key],
      }),
    ]);
    db.execute('INSERT INTO book_items VALUES (?,?,?,?,?)', [
      second['item_id'],
      second['book_id'],
      second['entry_id'],
      2,
      jsonEncode(second['source_ref']),
    ]);
    db.dispose();
    fixture.manifest['items'] = 2;
    await fixture.writeShard('entries', fixture.entries);
    await fixture.writeShard('items', fixture.items);
    await fixture.resignDatabase();
    book = await catalog.installNewBook(
      fixture.root.path,
      name: 'Fixture',
      glossLanguage: 'zh',
    );
    words = app.getWords(book);
  });
  tearDown(() async {
    await catalog.close();
    await AppLogService.instance.flushForTest();
    app.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });
  LexiconUserStoreV2 store() => LexiconUserStoreV2(app.isolatedConnection);
  void edit(int index, String story, int version) => store().saveOverlay(
    studyId: words[index].entryUid!,
    base: LexiconEntryV2.fromJson(fixture.entries.single),
    operations: [
      LexiconOverlayOp.set(['extensions', 'source', 'notes', 'story'], story),
    ],
    expectedVersion: version,
    eventId: 'edit-$index-$version',
  );
  String label(String key) => key;
  String story(WordEntry word) =>
      word.fields.firstWhere((f) => f.key == 'story').value.toString();

  test(
    'durable pins retain pre-edit and historical content with repeated questions',
    () async {
      final ids = [words[1].id!, words[0].id!, words[0].id!];
      final original = await catalog.capturePracticeContent(
        wordbookId: book,
        orderedIds: ids,
      );
      edit(0, 'first edit', 0);
      final edited = await catalog.capturePracticeContent(
        wordbookId: book,
        orderedIds: ids,
      );
      final eventCount = store().events().length;
      edit(0, 'later edit', 1);
      await catalog.close();
      app.dispose();
      app = await AppDatabaseService.openIsolated(
        p.join(root.path, 'app.sqlite'),
      );
      catalog = await LexiconApplicationCatalogV2.open(
        app,
        p.join(root.path, 'content'),
      );
      expect(catalog.practiceContentSnapshot(edited.id).length, 3);
      final before = await catalog.readPracticeContent(
        original.id,
        fieldLabel: label,
      );
      final after = await catalog.readPracticeContent(
        edited.id,
        fieldLabel: label,
      );
      expect(before.map((p) => p.word.id), ids);
      expect(before.map((p) => story(p.word)), everyElement('original story'));
      expect(after.map((p) => story(p.word)), [
        'original story',
        'first edit',
        'first edit',
      ]);
      expect(after[0].word.entryUid, isNot(after[1].word.entryUid));
      expect(after[1].word.entryUid, after[2].word.entryUid);
      final source =
          (after[1].content.data['extensions'] as Map)['source'] as Map;
      expect(source['enabled'], false);
      expect(store().events().length, eventCount + 1);
      final current = await catalog.hydrate(words[0], fieldLabel: label);
      expect(story(current!), 'later edit');
      final engine = DefaultPracticeSessionEngine.start(
        sessionId: edited.id,
        words: after.map((p) => p.word).toList(),
      );
      for (var i = 0; i < 3; i++) {
        expect(engine.snapshot.currentWord!.id, ids[i]);
        engine.submitAnswer(
          question: engine.snapshot.currentQuestion!,
          remembered: true,
        );
      }
      expect(engine.snapshot.answers.map((a) => a.questionIndex), [0, 1, 2]);
      expect(engine.snapshot.answers.map((a) => a.wordId), ids);
      final columns = app.isolatedConnection
          .select('PRAGMA table_info(v2_practice_content_items)')
          .map((row) => row['name']);
      expect(columns, isNot(contains('base_json')));
      expect(columns, isNot(contains('detail')));
      expect(columns, contains('overlay_event_id'));
    },
  );

  test('partial capture rolls back header and earlier batches', () async {
    final db = app.isolatedConnection;
    final priorEvents = store().events().length;
    await expectLater(
      catalog.capturePracticeContent(
        wordbookId: book,
        orderedIds: [...List.filled(100, words[0].id!), 999999],
      ),
      throwsStateError,
    );
    expect(db.select('SELECT * FROM v2_practice_content_snapshots'), isEmpty);
    expect(db.select('SELECT * FROM v2_practice_content_items'), isEmpty);
    expect(store().events().length, priorEvents);
    expect(app.getWords(book).map((w) => w.id), words.map((w) => w.id));
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test(
    'snapshot foreign keys retain its historical event and package',
    () async {
      edit(0, 'pinned', 0);
      final snap = await catalog.capturePracticeContent(
        wordbookId: book,
        orderedIds: [words[0].id!],
      );
      final db = app.isolatedConnection;
      expect(
        () => db.execute("DELETE FROM v2_mutations WHERE event_id='edit-0-0'"),
        throwsA(isA<SqliteException>()),
      );
      expect(
        () => db.execute('DELETE FROM v2_content_packages'),
        throwsA(isA<SqliteException>()),
      );
      final page = await catalog.readPracticeContent(
        snap.id,
        fieldLabel: label,
      );
      expect(story(page.single.word), 'pinned');
    },
  );

  test('capture validates scope and bounded page indices', () async {
    for (final ids in [
      <int>[],
      [-1],
      List.filled(50001, words[0].id!),
    ]) {
      await expectLater(
        catalog.capturePracticeContent(wordbookId: book, orderedIds: ids),
        throwsArgumentError,
      );
    }
    await expectLater(
      catalog.capturePracticeContent(
        wordbookId: book + 1,
        orderedIds: [words[0].id!],
      ),
      throwsA(isA<SqliteException>()),
    );
    final snap = await catalog.capturePracticeContent(
      wordbookId: book,
      orderedIds: words.map((w) => w.id!).toList(),
    );
    for (final limits in [0, 61]) {
      await expectLater(
        catalog.readPracticeContent(snap.id, fieldLabel: label, limit: limits),
        throwsArgumentError,
      );
    }
    await expectLater(
      catalog.readPracticeContent(snap.id, fieldLabel: label, offset: -1),
      throwsArgumentError,
    );
    expect(
      await catalog.readPracticeContent(snap.id, fieldLabel: label, offset: 2),
      isEmpty,
    );
    final page = await catalog.readPracticeContent(
      snap.id,
      fieldLabel: label,
      offset: 1,
      limit: 1,
    );
    expect(page.single.word.id, words[1].id);
    expect(() => catalog.practiceContentSnapshot('missing'), throwsStateError);
  });

  test(
    '50k references are captured in background and close waits for commit',
    () async {
      final ids = List.filled(50000, words[0].id!);
      final pending = catalog.capturePracticeContent(
        wordbookId: book,
        orderedIds: ids,
      );
      ids[0] = words[1].id!;
      await catalog.close();
      final snap = await pending;
      expect(snap.length, 50000);
      await expectLater(
        catalog.capturePracticeContent(
          wordbookId: book,
          orderedIds: [words[0].id!],
        ),
        throwsStateError,
      );
      await expectLater(
        catalog.readPracticeContent(snap.id, fieldLabel: label),
        throwsStateError,
      );
      catalog = await LexiconApplicationCatalogV2.open(
        app,
        p.join(root.path, 'content'),
      );
      final first = await catalog.readPracticeContent(
        snap.id,
        fieldLabel: label,
        limit: 1,
      );
      final last = await catalog.readPracticeContent(
        snap.id,
        fieldLabel: label,
        offset: 49999,
        limit: 1,
      );
      expect(first.single.word.id, words[0].id);
      expect(last.single.word.id, words[0].id);
      expect(
        app.isolatedConnection.select('PRAGMA foreign_key_check'),
        isEmpty,
      );
    },
  );

  test(
    'pinned page respects byte budget and can retry with a smaller page',
    () async {
      edit(0, 'x' * (1024 * 1024), 0);
      final snap = await catalog.capturePracticeContent(
        wordbookId: book,
        orderedIds: List.filled(5, words[0].id!),
      );
      await expectLater(
        catalog.readPracticeContent(snap.id, fieldLabel: label, limit: 5),
        throwsFormatException,
      );
      final page = await catalog.readPracticeContent(
        snap.id,
        fieldLabel: label,
        limit: 1,
      );
      expect(story(page.single.word).length, 1024 * 1024);
    },
  );

  test(
    'missing pinned package fails without changing snapshot or falling back',
    () async {
      final snap = await catalog.capturePracticeContent(
        wordbookId: book,
        orderedIds: [words[0].id!],
      );
      final active = catalog.installer.active(LexiconPackageFixture.bookId)!;
      final file = File(p.join(active.directory, 'content.sqlite'));
      final hidden = await file.rename('${file.path}.held');
      try {
        await expectLater(
          catalog.readPracticeContent(snap.id, fieldLabel: label),
          throwsA(isA<LexiconReadExceptionV2>()),
        );
        expect(catalog.practiceContentSnapshot(snap.id).length, 1);
        expect(
          catalog.installer.active(active.bookId)!.packageId,
          active.packageId,
        );
      } finally {
        await hidden.rename(file.path);
      }
      expect(
        (await catalog.readPracticeContent(
          snap.id,
          fieldLabel: label,
        )).single.word.id,
        words[0].id,
      );
    },
  );

  test(
    'large base entries can be read in order after a pinned overlay trims them',
    () async {
      final large = await LexiconPackageFixture.create(
        p.join(root.path, 'large-base'),
        sourceBookId: '55555555-5555-4555-8555-555555555555',
      );
      final entry = large.entries.single;
      entry['extensions']['source']['notes'] = {
        'story': 'x' * (3 * 1024 * 1024),
      };
      entry['revision'] = lexiconContentRevisionV2(entry);
      final content = sqlite3.open(p.join(large.root.path, 'content.sqlite'));
      try {
        content.execute('UPDATE entries SET revision=?,detail=?', [
          entry['revision'],
          jsonEncode({
            'senses': entry['senses'],
            'extensions': entry['extensions'],
          }),
        ]);
      } finally {
        content.dispose();
      }
      await large.writeShard('entries', large.entries);
      await large.resignDatabase();
      final largeBook = await catalog.installNewBook(
        large.root.path,
        name: 'Large base',
        glossLanguage: 'zh',
      );
      final largeWord = app.getWords(largeBook).single;
      store().saveOverlay(
        studyId: largeWord.entryUid!,
        base: LexiconEntryV2.fromJson(entry),
        operations: [
          LexiconOverlayOp.set([
            'extensions',
            'source',
            'notes',
            'story',
          ], 'trimmed'),
        ],
        expectedVersion: 0,
        eventId: 'trim-large-base',
      );
      final ids = [
        ...List.filled(3, largeWord.id!),
        words[1].id!,
        largeWord.id!,
      ];
      final snapshot = await catalog.capturePracticeContent(
        wordbookId: book,
        orderedIds: ids,
        scope: PracticeContentScopeV2.explicitQueue,
      );
      final page = await catalog.readPracticeContent(
        snapshot.id,
        fieldLabel: label,
      );
      expect(page.map((item) => item.word.id), ids);
      expect(page.map((item) => story(item.word)), [
        'trimmed',
        'trimmed',
        'trimmed',
        'original story',
        'trimmed',
      ]);
    },
  );

  test(
    'historical overlay rejects wrong identity and revision and indexes old events',
    () {
      final users = store();
      edit(0, 'first', 0);
      final pin = users.pinOverlay(words[0].entryUid!);
      edit(0, 'second', 1);
      final db = app.isolatedConnection;
      db.execute('DROP INDEX v2_overlay_event_version');
      final reopened = store();
      final base = LexiconEntryV2.fromJson(fixture.entries.single);
      expect(
        reopened.resolvePinned(words[0].entryUid!, base, pin).overlayVersion,
        1,
      );
      expect(
        () => reopened.resolvePinned(words[1].entryUid!, base, pin),
        throwsFormatException,
      );
      expect(
        () => reopened.resolvePinned(
          words[0].entryUid!,
          base,
          LexiconOverlayPinV2(
            version: 1,
            eventId: pin.eventId,
            revision: '0' * 64,
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => LexiconOverlayPinV2(version: 0, eventId: pin.eventId),
        throwsFormatException,
      );
      expect(() => users.pinOverlay('unknown'), throwsStateError);
    },
  );
}

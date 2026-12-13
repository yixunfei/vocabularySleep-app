import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_content_worker_v2.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'support/lexicon_package_fixture.dart';
import 'test_support/app_state_test_doubles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory temp;
  late AppDatabaseService app;
  late Database db;
  late LexiconApplicationCatalogV2 catalog;
  late LexiconPackageFixture fixture;
  var defaultPathRequests = 0;

  Future<int> install() => catalog.installNewBook(
    fixture.root.path,
    name: 'Fixture',
    glossLanguage: 'zh',
  );

  setUp(() async {
    defaultPathRequests = 0;
    temp = await Directory.systemTemp.createTemp('lexicon-app-v2-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          defaultPathRequests++;
          return temp.path;
        });
    AppLogService.instance.resetForTest();
    app = await AppDatabaseService.createIsolated(
      p.join(temp.path, 'app.sqlite'),
    );
    db = app.isolatedConnection;
    catalog = await LexiconApplicationCatalogV2.open(
      app,
      p.join(temp.path, 'content'),
    );
    fixture = await LexiconPackageFixture.create(p.join(temp.path, 'source'));
  });
  tearDown(() async {
    await catalog.close();
    app.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await temp.delete(recursive: true);
  });

  test(
    'explicit isolated factory refuses existing and unmarked sources',
    () async {
      expect(app.getWordbooks().map((b) => b.path).toSet(), {
        'builtin:favorites',
        'builtin:task',
      });
      await expectLater(
        AppDatabaseService.createIsolated(app.dbPath),
        throwsA(isA<FileSystemException>()),
      );
      final unmarked = p.join(temp.path, 'unmarked.sqlite');
      final other = sqlite3.open(unmarked);
      other.execute(
        'CREATE TABLE keep(value TEXT); INSERT INTO keep VALUES (\'untouched\')',
      );
      other.dispose();
      final before = sha256.convert(await File(unmarked).readAsBytes());
      await expectLater(
        AppDatabaseService.openIsolated(unmarked),
        throwsStateError,
      );
      expect(sha256.convert(await File(unmarked).readAsBytes()), before);
      final reopened = await AppDatabaseService.openIsolated(app.dbPath);
      expect(reopened.getWordbooks(), hasLength(2));
      reopened.dispose();
      await reopened.init();
      expect(reopened.getWordbooks(), hasLength(2));
      reopened.dispose();
      expect(defaultPathRequests, 0);
    },
  );

  test(
    'switching readers preserves book scope and revalidates eviction',
    () async {
      final firstBook = await install();
      final others = await Future.wait([
        LexiconPackageFixture.create(
          p.join(temp.path, 'second'),
          lemma: 'present',
          sourceBookId: '55555555-5555-4555-8555-555555555555',
        ),
        LexiconPackageFixture.create(
          p.join(temp.path, 'third'),
          lemma: 'offer',
          sourceBookId: '66666666-6666-4666-8666-666666666666',
        ),
      ]);
      final books = [firstBook];
      for (final pack in others) {
        books.add(
          await catalog.installNewBook(
            pack.root.path,
            name: pack.entries.single['lemma'] as String,
            glossLanguage: 'zh',
          ),
        );
      }
      final rows = books.map((book) => app.getWordsLite(book).single).toList();
      Future<String> read(int index) async {
        final detail = await catalog.hydrate(
          rows[index],
          fieldLabel: (key) => key,
        );
        expect(detail!.entryUid, rows[index].entryUid);
        return detail.word;
      }

      expect(await read(0), 'gift');
      expect(await read(1), 'present');
      expect(await read(0), 'gift');
      expect(await read(2), 'offer');
      final selection = catalog.installer.active(
        others.first.manifest['book']['book_id'] as String,
      )!;
      final manifest = File(p.join(selection.directory, 'manifest.json'));
      final original = await manifest.readAsBytes();
      await manifest.writeAsString('{}');
      try {
        await expectLater(read(1), throwsA(isA<LexiconReadExceptionV2>()));
        expect(await read(0), 'gift');
      } finally {
        await manifest.writeAsBytes(original);
      }
      expect(await read(1), 'present');
    },
  );

  test(
    'fresh canonical catalogs omit unused indexes and reopen preserves schema',
    () async {
      const indexes = [
        (
          'idx_words_search_meaning',
          'CREATE INDEX idx_words_search_meaning ON words(wordbook_id, search_meaning)',
        ),
        (
          'idx_words_search_details',
          'CREATE INDEX idx_words_search_details ON words(wordbook_id, search_details)',
        ),
        (
          'idx_words_search_details_compact',
          'CREATE INDEX idx_words_search_details_compact ON words(wordbook_id, search_details_compact)',
        ),
      ];
      Map<Object?, Object?> detailIndexes(Database connection) => {
        for (final row in connection.select(
          'SELECT name,sql FROM sqlite_schema WHERE name IN (?,?,?)',
          indexes.map((index) => index.$1).toList(),
        ))
          row['name']: row['sql'],
      };

      final legacy = await AppDatabaseService.createIsolated(
        p.join(temp.path, 'legacy.sqlite'),
      );
      try {
        expect(
          detailIndexes(legacy.isolatedConnection),
          Map.fromEntries(indexes.map((index) => MapEntry(index.$1, index.$2))),
        );
      } finally {
        legacy.dispose();
      }
      expect(detailIndexes(db), isEmpty);
      final book = await install();
      final word = app.getWordsLite(book).single;
      for (final (mode, query) in [('meaning', '礼物'), ('fuzzy', '礼物')]) {
        expect(
          app.searchWords(book, query: query, mode: mode).single.id,
          word.id,
        );
      }

      // Model a catalog initialized before the index policy was introduced.
      for (final (_, definition) in indexes) {
        db.execute(definition);
      }
      final established = detailIndexes(db);
      final reopened = await AppDatabaseService.openIsolated(app.dbPath);
      try {
        final reopenedCatalog = await LexiconApplicationCatalogV2.open(
          reopened,
          p.join(temp.path, 'content'),
        );
        try {
          expect(detailIndexes(reopened.isolatedConnection), established);
          expect(reopened.getWordsLite(book).single.entryUid, word.entryUid);
        } finally {
          await reopenedCatalog.close();
        }
      } finally {
        reopened.dispose();
      }
    },
  );

  test(
    'native summary/search IDs join canonical details without full copies',
    () async {
      final book = await install();
      final word = app.getWordsLite(book).single;
      expect(word.word, 'gift');
      for (final query in ['gift', '礼物']) {
        expect(
          app.searchWords(book, query: query, mode: 'all').single.id,
          word.id,
        );
      }
      final stored = db.select('SELECT * FROM words WHERE id=?', [
        word.id,
      ]).single;
      expect(stored['entry_json'], isNull);
      expect(stored['extension_json'], isNull);
      expect(db.select('SELECT * FROM word_fields'), isEmpty);
      final study = db.select('SELECT * FROM v2_study_items').single;
      expect(study['local_id'], word.id);
      expect(study['study_id'], word.entryUid);
      expect(study['legacy_word_id'], isNull);
      final full = await catalog.hydrate(word, fieldLabel: (key) => key);
      expect(full!.id, word.id);
      expect(full.entryUid, word.entryUid);
      expect(full.displayMeaning, contains('礼物'));
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      expect(db.select('SELECT * FROM v2_app_import_rows'), isEmpty);
    },
  );

  test(
    'activation failure restores consumed staging, pointer and study records',
    () async {
      fixture = await LexiconPackageFixture.create(
        p.join(temp.path, 'multi-batch-source'),
        occurrences: 121,
      );
      db.execute('''
        CREATE TRIGGER fail_adopt BEFORE INSERT ON v2_app_word_refs
        WHEN (SELECT sort_index FROM words WHERE id=NEW.word_id)=61
        BEGIN
          SELECT CASE WHEN EXISTS(SELECT 1 FROM v2_app_import_rows WHERE ordinal<=60)
          THEN RAISE(ABORT,'first batch still staged') END;
          SELECT RAISE(ABORT,'injected after staging release');
        END
      ''');
      await expectLater(
        install(),
        throwsA(
          isA<SqliteException>().having(
            (error) => error.message,
            'message',
            contains('injected after staging release'),
          ),
        ),
      );
      expect(catalog.installer.active(LexiconPackageFixture.bookId), isNull);
      for (final table in [
        'words',
        'v2_app_books',
        'v2_study_items',
        'v2_mutations',
      ]) {
        expect(db.select('SELECT * FROM $table'), isEmpty, reason: table);
      }
      expect(
        db.select('SELECT status FROM v2_app_import_jobs').single['status'],
        'ready',
      );
      final original = db.select(
        'SELECT * FROM v2_app_import_rows ORDER BY ordinal',
      );
      expect(
        original.map((row) => row['item_id']),
        fixture.items.map((item) => item['item_id']),
      );
      db.execute('DROP TRIGGER fail_adopt');
      final book = await install();
      expect(app.getWordbooks(), hasLength(3));
      expect(app.getWordsLite(book, limit: 121), hasLength(121));
      expect(
        db.select('SELECT * FROM v2_app_import_rows ORDER BY ordinal'),
        original,
      );
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      expect(
        catalog.installer.active(LexiconPackageFixture.bookId)!.generation,
        1,
      );
    },
  );

  test(
    'concurrent adoption has one winner; legacy writes cannot desynchronize it',
    () async {
      final results = await Future.wait(
        List.generate(2, (_) async {
          try {
            return await install();
          } catch (error) {
            return error;
          }
        }),
      );
      expect(results.whereType<int>(), hasLength(1));
      expect(results.whereType<StateError>(), hasLength(1));
      expect(db.select('SELECT * FROM v2_study_items'), hasLength(1));
      expect(
        () => db.execute("UPDATE words SET word='wrong'"),
        throwsA(isA<SqliteException>()),
      );
      expect(
        () => db.execute('DELETE FROM words'),
        throwsA(isA<SqliteException>()),
      );
      final active = catalog.installer.active(LexiconPackageFixture.bookId)!;
      await expectLater(
        catalog.installer.selectRetained(
          active.bookId,
          active.packageId,
          expectedGeneration: active.generation,
        ),
        throwsStateError,
      );
      await expectLater(install(), throwsStateError);
      expect(catalog.installer.active(active.bookId)!.generation, 1);
    },
  );

  test(
    'native AppState durable answer is idempotent for a v2 study identity',
    () async {
      final book = await install();
      final full = (await catalog.hydrate(
        app.getWordsLite(book).single,
        fieldLabel: (key) => key,
      ))!;
      final settings = SettingsService(app);
      final state = AppState(
        database: app,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(app, settings: settings),
      );
      try {
        final submission = PracticeSessionSubmission(
          question: const PracticeQuestionIdentity(
            sessionId: 'lexicon-v2',
            index: 0,
          ),
          entry: full,
          remembered: true,
          createdAt: DateTime.now(),
        );
        for (var i = 0; i < 2; i++) {
          await state.commitPracticeSessionAnswer(
            submission: submission,
            title: 'Fixture',
            words: [full],
          );
        }
        expect(state.practiceTodayReviewed, 1);
        expect(
          db.select('SELECT * FROM practice_answer_receipts'),
          hasLength(1),
        );
        expect(db.select('SELECT * FROM word_memory_events'), hasLength(1));
        final progress = db.select('SELECT * FROM progress').single;
        expect(progress['word_id'], full.id);
        expect(progress['times_played'], 1);
        expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      } finally {
        await state.closePracticePersistence();
        state.dispose();
      }
    },
  );

  test(
    'close settles queued reads and in-flight prepare before disposal',
    () async {
      final book = await install();
      final word = app.getWordsLite(book).single;
      final reads = List.generate(9, (_) async {
        try {
          return await catalog.hydrate(word, fieldLabel: (key) => key);
        } catch (error) {
          return error;
        }
      });
      final closing = catalog.close();
      await closing;
      expect(identical(closing, catalog.close()), isTrue);
      final results = await Future.wait(reads);
      expect(results.whereType<StateError>(), hasLength(9));
      await expectLater(install(), throwsStateError);
      catalog = await LexiconApplicationCatalogV2.open(
        app,
        p.join(temp.path, 'content'),
      );
      final installing = install();
      final failure = expectLater(installing, throwsStateError);
      await catalog.close();
      await failure;
      expect(db.select('SELECT * FROM words'), hasLength(1));
    },
  );

  test(
    'new native IDs preserve unrelated legacy words and their progress',
    () async {
      final legacyBook = app.createWordbook('Existing');
      app.addWord(legacyBook, const WordEntryPayload(word: 'kept', fields: []));
      final legacy = app.getWordsLite(legacyBook).single;
      app.upsertWordMemoryProgress(
        WordMemoryProgress(wordId: legacy.id!, timesPlayed: 7),
      );
      final book = await install();
      final native = app.getWordsLite(book).single;
      expect(native.id, isNot(legacy.id));
      final binding = db.select('SELECT * FROM v2_study_items').single;
      expect(binding['local_id'], native.id);
      expect(binding['legacy_word_id'], isNull);
      expect(app.getWordMemoryProgress(legacy.id!)!.timesPlayed, 7);
      expect(app.getWordMemoryProgress(native.id!), isNull);
      expect(app.getWordsLite(legacyBook).single.word, 'kept');
    },
  );

  test(
    'summary staging falls back without dropping large valid occurrences',
    () async {
      fixture = await LexiconPackageFixture.create(
        p.join(temp.path, 'large-source'),
        lemma: 'x' * (1024 * 1024),
        occurrences: 9,
      );
      final book = await install();
      expect(app.getWordsLite(book), hasLength(9));
      expect(
        db
            .select('SELECT COUNT(DISTINCT study_id) AS n FROM v2_study_items')
            .single['n'],
        9,
      );
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  final real = Directory(
    'build/wordbook_pipeline_631/new_concept_occurrences_package',
  );
  test(
    'real 908 occurrences retain distinct native progress and canonical refs',
    () async {
      app.setSetting('unrelated-test-setting', 'preserved');
      final source = File(p.join(real.path, 'content.sqlite'));
      final before = await sha256.bind(source.openRead()).first;
      final book = await catalog.installNewBook(
        real.path,
        name: 'New concept',
        glossLanguage: 'zh',
      );
      final words = app.getWordsLite(book, limit: 1000);
      expect(words, hasLength(908));
      final bindings = db.select('SELECT * FROM v2_study_items');
      expect(bindings.map((r) => r['entry_id']).toSet(), hasLength(870));
      expect(bindings.map((r) => r['study_id']).toSet(), hasLength(908));
      final duplicate = db
          .select(
            'SELECT entry_id FROM v2_study_items GROUP BY entry_id HAVING COUNT(*)>1 LIMIT 1',
          )
          .single['entry_id'];
      final occurrences = bindings
          .where((r) => r['entry_id'] == duplicate)
          .toList();
      final first = occurrences.first['local_id'] as int;
      final second = occurrences[1]['local_id'] as int;
      app.upsertWordMemoryProgress(
        WordMemoryProgress(wordId: first, timesPlayed: 3),
      );
      expect(app.getWordMemoryProgress(first)!.timesPlayed, 3);
      expect(app.getWordMemoryProgress(second), isNull);
      for (final id in [first, second]) {
        final hydrated = await catalog.hydrate(
          words.firstWhere((w) => w.id == id),
          fieldLabel: (key) => key,
        );
        expect(hydrated!.id, id);
        expect(hydrated.word, isNotEmpty);
      }
      expect(app.getSetting('unrelated-test-setting'), 'preserved');
      expect(db.select('SELECT * FROM word_fields'), isEmpty);
      expect(
        db.select('SELECT * FROM words WHERE entry_json IS NOT NULL'),
        isEmpty,
      );
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      expect(await sha256.bind(source.openRead()).first, before);
    },
    skip: !real.existsSync()
        ? 'Requires isolated PLAN_631 real package'
        : false,
  );

  test(
    'backup and text export remain within explicit isolated directory',
    () async {
      await install();
      final backup = await app.createSafetyBackup(reason: 'lexicon-test');
      final exported = await app.writeTextExport(
        contents: 'fixture',
        defaultFileStem: 'fixture',
        extension: 'txt',
      );
      expect(p.isWithin(temp.path, backup), isTrue);
      expect(p.isWithin(temp.path, exported), isTrue);
      final snapshot = sqlite3.open(backup, mode: OpenMode.readOnly);
      try {
        assertIsolatedApplicationConnection(snapshot);
        expect(snapshot.select('SELECT * FROM v2_app_word_refs'), hasLength(1));
      } finally {
        snapshot.dispose();
      }
    },
  );
}

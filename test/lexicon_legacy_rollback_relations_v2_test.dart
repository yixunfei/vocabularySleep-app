import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_rollback_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_collection_worker.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_query_worker.dart';

import 'support/lexicon_package_fixture.dart';
import 'support/lexicon_shadow_process_fixture.dart';
import 'support/lexicon_update_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late String legacy, current, content;
  late int book, favorites, task, copyId;
  void edit(String path, void Function(Database) action) {
    final db = sqlite3.open(path);
    try {
      action(db);
    } finally {
      db.dispose();
    }
  }

  void seal(String path) =>
      edit(path, (db) => db.execute('PRAGMA journal_mode=DELETE'));
  String digest(String path) =>
      sha256.convert(File(path).readAsBytesSync()).toString();
  Future<String> create() async => (await createLexiconLegacyRollbackV2(
    legacyCheckpointPath: legacy,
    currentCheckpointPath: current,
    outputRoot: root.path,
    fieldLabel: (key) => key,
  )).directory;
  Future<AppDatabaseService> open(String directory) =>
      AppDatabaseService.openIsolated(p.join(directory, 'application.sqlite'));

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lrrel-');
    final fixture = await createShadowProcessFixture(
      root.path,
      configureSource: (app) {
        final db = app.isolatedConnection;
        favorites =
            db
                    .select(
                      "SELECT id FROM wordbooks WHERE path='builtin:favorites'",
                    )
                    .single['id']
                as int;
        task =
            db
                    .select(
                      "SELECT id FROM wordbooks WHERE path='builtin:task'",
                    )
                    .single['id']
                as int;
        app.addWord(
          favorites,
          const WordEntryPayload(
            word: 'copy-only',
            entryUid: 'independent-copy',
            fields: [
              WordFieldItem(
                key: 'meaning',
                label: 'meaning',
                value: 'copy value',
              ),
            ],
          ),
        );
        copyId = db.select('SELECT max(id) n FROM words').single['n'] as int;
        db.execute(
          'INSERT INTO progress(word_id,times_correct) VALUES(2,9),(?,5)',
          [copyId],
        );
      },
    );
    legacy = fixture['source'] as String;
    book = fixture['book'] as int;
    final job = fixture['job'] as String;
    await resumeLexiconShadowAdoptionV2(job);
    current = p.join(job, 'application.sqlite');
    content = p.join(job, 'content');
    final app = await AppDatabaseService.openIsolated(current);
    final catalog = await LexiconApplicationCatalogV2.open(app, content);
    try {
      app.upsertWord(
        favorites,
        app.getWordsLiteByIds(book, [2]).single.toPayload(),
      );
      app.upsertWord(task, app.getWordsLiteByIds(book, [1]).single.toPayload());
      final original = await LexiconPackageFixture.create(
        p.join(root.path, 'template'),
      );
      final update = await createLexiconUpdateFixture(
        p.join(root.path, 'update'),
        original,
        [3, 1],
      );
      final result = await catalog.updateBook(
        update.root.path,
        wordbookId: book,
        expectedGeneration: 1,
        requestId: '66666666-6666-4666-8666-666666666666',
      );
      expect(result.retired, 1);
      expect(result.added, 1);
    } finally {
      await catalog.close();
      app.dispose();
    }
    seal(legacy);
    seal(current);
    edit(
      current,
      (db) => db.execute('UPDATE v2_collection_members SET rowid=rowid+30'),
    );
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });

  test(
    'retired content stays hidden in source but readable through its shared collection ID',
    () async {
      final legacySha = digest(legacy), currentSha = digest(current);
      final directory = await create();
      expect(
        (await verifyLexiconLegacyRollbackV2(directory)).convertedWords,
        3,
      );
      expect(digest(legacy), legacySha);
      expect(digest(current), currentSha);
      final app = await open(directory);
      try {
        expect(app.getWordsLite(book).map((w) => w.id), [4, 1]);
        expect(app.getWordsLite(favorites).map((w) => w.id).toSet(), {
          2,
          copyId,
        });
        expect(app.getWordsLite(task).map((w) => w.id), [1]);
        expect(
          app.searchWordsLite(book, query: 'personal-1', mode: 'word'),
          isEmpty,
        );
        expect(
          app
              .searchWordsLite(favorites, query: 'personal-1', mode: 'word')
              .single
              .id,
          2,
        );
        final retired = app.hydrateWordEntry(
          app.getWordsLiteByIds(favorites, [2]).single,
        )!;
        expect(retired.word, 'personal-1');
        expect(retired.meaning, 'meaning-1');
        expect(retired.wordbookId, book);
        final db = app.isolatedConnection;
        expect(
          db
              .select(
                'SELECT word_id,times_correct FROM progress ORDER BY word_id',
              )
              .map((r) => r.values.toList()),
          [
            [2, 9],
            [copyId, 5],
          ],
        );
        expect(
          db
              .select(
                'SELECT word_id,retired_generation FROM lexicon_rollback_retired_words',
              )
              .single
              .values,
          [2, 2],
        );
        expect(db.select('SELECT count(*) n FROM words').single['n'], 4);
        expect(db.select('PRAGMA foreign_key_check'), isEmpty);
        expect(
          db
              .select(
                'SELECT rowid FROM lexicon_rollback_collection_members ORDER BY rowid',
              )
              .map((r) => r['rowid']),
          [31, 32],
        );
        expect(
          app.getWordbooks().singleWhere((b) => b.id == book).wordCount,
          2,
        );
        expect(
          app.getWordbooks().singleWhere((b) => b.id == favorites).wordCount,
          2,
        );
      } finally {
        app.dispose();
      }
      final target = p.join(directory, 'application.sqlite');
      final index = await loadWordbookLiteIndexInBackground(
        databasePath: target,
        wordbookId: book,
        limit: -1,
      );
      expect(index.orderedIds, [4, 1]);
      final snapshot = await loadPracticeCollectionSnapshot(
        databasePath: target,
        wordbookId: favorites,
        orderedIds: [2, copyId],
      );
      expect(snapshot.map((w) => w.id), [2, copyId]);
      expect(snapshot.map((w) => w.meaning), ['meaning-1', 'copy value']);
    },
  );

  test(
    'collection edits, remove, re-add and clear keep source progress and identity across reopen',
    () async {
      final directory = await create();
      var app = await open(directory);
      try {
        var retired = app.hydrateWordEntry(
          app.getWordsLiteByIds(favorites, [2]).single,
        )!;
        app.updateWord(
          wordbookId: favorites,
          sourceWordId: 2,
          sourceWord: retired.word,
          payload: retired.toPayload().copyWith(word: 'retired edited'),
        );
        retired = app.getFullWordsByIds([2])[2]!;
        expect(retired.wordbookId, book);
        expect(retired.word, 'retired edited');
        app.deleteWordByEntryIdentity(favorites, retired);
        expect(app.getWordsLite(favorites).single.id, copyId);
        expect(app.getFullWordsByIds([2])[2]!.word, 'retired edited');
        expect(app.upsertWord(favorites, retired.toPayload()), isTrue);
        expect(app.upsertWord(favorites, retired.toPayload()), isFalse);
        app.clearWordbook(task);
        expect(app.getWordsLite(task), isEmpty);
        expect(app.getFullWordsByIds([1]).containsKey(1), isTrue);
        app.deleteWord(favorites, 'retired edited');
        expect(app.getWordsLite(favorites).single.id, copyId);
        app.upsertWord(favorites, retired.toPayload());
      } finally {
        app.dispose();
      }
      app = await open(directory);
      try {
        expect(app.getWordsLite(favorites).map((w) => w.id).toSet(), {
          2,
          copyId,
        });
        expect(app.getWordsLite(book).map((w) => w.id), [4, 1]);
        expect(
          app.isolatedConnection
              .select('SELECT times_correct FROM progress WHERE word_id=2')
              .single
              .values,
          [9],
        );
      } finally {
        app.dispose();
      }
    },
  );

  test(
    'relation identity, source deletion and nonmember edits cannot silently rewrite another item',
    () async {
      final app = await open(await create());
      try {
        final retired = app.getFullWordsByIds([2])[2]!;
        expect(
          () => app.updateWord(
            wordbookId: favorites,
            sourceWordId: 2,
            sourceWord: retired.word,
            payload: retired.toPayload().copyWith(entryUid: 'changed-identity'),
          ),
          throwsA(isA<SqliteException>()),
        );
        expect(
          () => app.isolatedConnection.execute('DELETE FROM words WHERE id=2'),
          throwsA(isA<SqliteException>()),
        );
        final copied = app.getFullWordsByIds([copyId])[copyId]!;
        expect(
          () => app.updateWord(
            wordbookId: favorites,
            sourceWordId: 4,
            sourceWord: copied.word,
            payload: copied.toPayload().copyWith(word: 'wrong target'),
          ),
          throwsStateError,
        );
        expect(app.getFullWordsByIds([copyId])[copyId]!.word, 'copy-only');
        expect(app.getFullWordsByIds([2])[2]!.entryUid, retired.entryUid);
      } finally {
        app.dispose();
      }
    },
  );

  test(
    'canonical initialization is rejected before adding any canonical tables',
    () async {
      final directory = await create();
      final app = await open(directory);
      try {
        await expectLater(
          LexiconApplicationCatalogV2.open(app, p.join(directory, 'content')),
          throwsStateError,
        );
        expect(app.initializeLexiconCollections, throwsStateError);
        expect(
          app.isolatedConnection.select(
            "SELECT name FROM sqlite_master WHERE name IN ('v2_content_meta','v2_user_meta')",
          ),
          isEmpty,
        );
        expect(app.getWordsLite(favorites), hasLength(2));
      } finally {
        app.dispose();
      }
    },
  );

  test(
    'unknown relationship columns and namespace collisions are refused',
    () async {
      edit(
        current,
        (db) => db.execute(
          'ALTER TABLE v2_collection_members ADD COLUMN unknown_data BLOB',
        ),
      );
      await expectLater(create(), throwsStateError);
      edit(
        current,
        (db) => db.execute(
          'ALTER TABLE v2_collection_members DROP COLUMN unknown_data; CREATE TABLE lexicon_rollback_study_items(value)',
        ),
      );
      await expectLater(create(), throwsStateError);
    },
  );

  test('native relationship guards reject a non-special collection', () async {
    final app = await open(await create());
    try {
      final uid = app.getFullWordsByIds([1])[1]!.entryUid;
      expect(
        () => app.isolatedConnection.execute(
          'INSERT INTO lexicon_rollback_collection_members VALUES(?,?,?)',
          [book, uid, 1],
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(
        () => app.isolatedConnection.execute(
          'UPDATE lexicon_rollback_collection_members SET collection_wordbook_id=? WHERE collection_wordbook_id=?',
          [book, task],
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(
        () => app.isolatedConnection.execute(
          "UPDATE lexicon_rollback_study_items SET study_id='mismatch' WHERE word_id=1",
        ),
        throwsA(isA<SqliteException>()),
      );
    } finally {
      app.dispose();
    }
  });

  test('source view drift is refused without rewriting the source', () async {
    edit(
      current,
      (db) => db.execute(
        'DROP VIEW v2_wordbook_scope; CREATE VIEW v2_wordbook_scope AS SELECT wordbook_id,id word_id FROM words',
      ),
    );
    final before = digest(current);
    await expectLater(create(), throwsStateError);
    expect(digest(current), before);
    edit(current, (db) => db.execute('DROP VIEW v2_wordbook_scope'));
    await expectLater(create(), throwsStateError);
  });

  test('a restoration trigger cannot discard preserved membership', () async {
    edit(
      current,
      (db) => db.execute(
        '''CREATE TRIGGER corrupt_rollback_members
      AFTER INSERT ON word_fields BEGIN DELETE FROM lexicon_rollback_collection_members; END''',
      ),
    );
    final before = digest(current);
    await expectLater(create(), throwsStateError);
    expect(digest(current), before);
  });

  test(
    'a copied member with the reference study identity requires reconciliation',
    () async {
      edit(
        current,
        (db) => db.execute(
          'UPDATE words SET entry_uid=(SELECT study_id FROM v2_app_word_refs WHERE word_id=2) WHERE id=?',
          [copyId],
        ),
      );
      final before = digest(current);
      await expectLater(create(), throwsStateError);
      expect(digest(current), before);
    },
  );

  test(
    'pre-freeze artifacts and runtime markers are explicitly refused',
    () async {
      final directory = await create();
      final manifestFile = File(p.join(directory, 'rollback.json'));
      final manifest = jsonDecode(manifestFile.readAsStringSync()) as Map;
      expect(manifest['format'], 'lexicon.legacy-rollback.v4');
      manifest['format'] = 'lexicon.legacy-rollback.v2';
      manifestFile.writeAsStringSync(jsonEncode(manifest));
      await expectLater(
        verifyLexiconLegacyRollbackV2(directory),
        throwsStateError,
      );
      final path = p.join(directory, 'application.sqlite');
      edit(
        path,
        (db) => db.execute('UPDATE lexicon_rollback_meta SET version=2'),
      );
      final before = digest(path);
      await expectLater(open(directory), throwsStateError);
      expect(digest(path), before);
    },
  );
}

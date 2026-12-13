import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_materialization_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_rollback_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import 'support/lexicon_package_fixture.dart';
import 'support/lexicon_shadow_process_fixture.dart';
import 'support/lexicon_update_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late String legacy, current, content, study;
  late int book, added;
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

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lrnew-');
    final fixture = await createShadowProcessFixture(
      root.path,
      configureSource: (app) {
        final db = app.isolatedConnection;
        db.execute("UPDATE sqlite_sequence SET seq=40 WHERE name='words'");
        db.execute('ALTER TABLE word_fields ADD COLUMN opaque BLOB');
        db.execute("UPDATE word_fields SET opaque=x'0080ff'");
      },
    );
    legacy = fixture['source'] as String;
    book = fixture['book'] as int;
    final job = fixture['job'] as String;
    await resumeLexiconShadowAdoptionV2(job);
    current = p.join(job, 'application.sqlite');
    content = p.join(job, 'content');
    final original = await LexiconPackageFixture.create(
      p.join(root.path, 'template'),
    );
    final update = await createLexiconUpdateFixture(
      p.join(root.path, 'updated'),
      original,
      [3, 1, 2],
    );
    final app = await AppDatabaseService.openIsolated(current);
    final catalog = await LexiconApplicationCatalogV2.open(app, content);
    try {
      final result = await catalog.updateBook(
        update.root.path,
        wordbookId: book,
        expectedGeneration: 1,
        requestId: '44444444-4444-4444-8444-444444444444',
      );
      expect(result.added, 1);
      expect(result.retired, 0);
      final summary = app.getWordsLite(book).first;
      added = summary.id!;
      study = summary.entryUid!;
      expect(added, 41);
      final draft = await catalog.loadEditDraft(summary);
      await catalog.saveOverlay(
        summary: summary,
        expectedContentRevision: draft.upstream.revision,
        expectedOverlayVersion: draft.overlayVersion,
        operations: [
          LexiconOverlayOp.set(['lemma'], 'new personal word'),
          LexiconOverlayOp.set(
            ['extensions', 'private'],
            {'enabled': false, 'count': 9007199254740993},
          ),
        ],
        eventId: 'new-item-edit',
      );
      final db = app.isolatedConnection;
      db.execute('INSERT INTO progress(word_id,times_correct) VALUES(?,9)', [
        added,
      ]);
      db.execute('ALTER TABLE words ADD COLUMN opaque_current BLOB');
      db.execute('DROP TRIGGER v2_app_guard_words_update');
      db.execute("UPDATE words SET opaque_current=x'80ff00' WHERE id=?", [
        added,
      ]);
      db.execute(
        "CREATE TABLE new_word_relation(word_id INTEGER REFERENCES words(id),payload BLOB); INSERT INTO new_word_relation VALUES($added,x'00ff')",
      );
    } finally {
      await catalog.close();
      app.dispose();
    }
    seal(legacy);
    seal(current);
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });

  test(
    'new package member rolls back with its existing ID, edits, order and progress',
    () async {
      final oldSha = digest(legacy), newSha = digest(current);
      final directory = await create();
      expect(
        (await verifyLexiconLegacyRollbackV2(directory)).convertedWords,
        3,
      );
      expect(digest(legacy), oldSha);
      expect(digest(current), newSha);
      final target = p.join(directory, 'application.sqlite');
      var app = await AppDatabaseService.openIsolated(target);
      try {
        expect(app.getWordsLite(book).map((w) => w.id), [added, 1, 2]);
        final word = app.hydrateWordEntry(
          app.getWordsLiteByIds(book, [added]).single,
        )!;
        final restored = readLexiconLegacyMaterializationV2(
          payload: word.toPayload(),
          localId: added,
        );
        expect(restored.binding.legacyWordId, isNull);
        expect(restored.binding.studyId, study);
        expect(word.word, 'new personal word');
        expect(word.schemaVersion, 'wordbook.v1');
        expect((restored.content.data['extensions'] as Map)['private'], {
          'enabled': false,
          'count': 9007199254740993,
        });
        final db = app.isolatedConnection;
        expect(
          db
              .select('SELECT times_correct FROM progress WHERE word_id=?', [
                added,
              ])
              .single
              .values,
          [9],
        );
        expect(
          db
              .select('SELECT word_id,hex(payload) FROM new_word_relation')
              .single
              .values,
          [added, '00FF'],
        );
        expect(
          db
              .select('SELECT hex(opaque_current) FROM words WHERE id=?', [
                added,
              ])
              .single
              .values,
          ['80FF00'],
        );
        expect(
          db
              .select(
                'SELECT id,hex(opaque) FROM word_fields WHERE word_id IN (1,2) ORDER BY id',
              )
              .map((r) => r.values.toList()),
          [
            [1, '0080FF'],
            [2, '0080FF'],
          ],
        );
        expect(
          db.select('SELECT count(*) n FROM word_fields WHERE word_id=?', [
            added,
          ]).single['n'],
          greaterThan(0),
        );
        expect(db.select('PRAGMA foreign_key_check'), isEmpty);
        app.updateWord(
          wordbookId: book,
          sourceWordId: added,
          sourceWord: word.word,
          payload: word.toPayload().copyWith(word: 'edited in legacy'),
        );
      } finally {
        app.dispose();
      }
      app = await AppDatabaseService.openIsolated(target);
      try {
        expect(
          app.getWordsLiteByIds(book, [added]).single.word,
          'edited in legacy',
        );
      } finally {
        app.dispose();
      }
    },
  );

  test(
    'a newly installed canonical book keeps all local identities on rollback',
    () async {
      final package = await LexiconPackageFixture.create(
        p.join(root.path, 'newbook'),
        lemma: 'new book word',
      );
      const id = '55555555-5555-4555-8555-555555555555';
      package.manifest['book']['book_id'] = id;
      package.items.single['book_id'] = id;
      edit(p.join(package.root.path, 'content.sqlite'), (db) {
        db.execute('UPDATE books SET book_id=?,detail=?', [
          id,
          jsonEncode(package.manifest['book']),
        ]);
        db.execute('UPDATE book_items SET book_id=?', [id]);
      });
      await package.writeShard('items', package.items);
      await package.resignDatabase();
      final app = await AppDatabaseService.openIsolated(current);
      final catalog = await LexiconApplicationCatalogV2.open(app, content);
      late int installed, localId;
      late String uid;
      try {
        installed = await catalog.installNewBook(
          package.root.path,
          name: 'installed after migration',
          glossLanguage: 'zh',
        );
        final word = app.getWordsLite(installed).single;
        localId = word.id!;
        uid = word.entryUid!;
      } finally {
        await catalog.close();
        app.dispose();
      }
      seal(current);
      final directory = await create();
      expect(
        (await verifyLexiconLegacyRollbackV2(directory)).convertedWords,
        4,
      );
      final restored = await AppDatabaseService.openIsolated(
        p.join(directory, 'application.sqlite'),
      );
      try {
        final word = restored.hydrateWordEntry(
          restored.getWordsLite(installed).single,
        )!;
        expect(word.id, localId);
        expect(word.entryUid, uid);
        expect(word.word, 'new book word');
        expect(word.meaning, isNotEmpty);
        final record = readLexiconLegacyMaterializationV2(
          payload: word.toPayload(),
          localId: localId,
        );
        expect(record.binding.bookId, id);
        expect(record.binding.legacyWordId, isNull);
        expect(
          restored.getWordbooks().singleWhere((b) => b.id == installed).name,
          'installed after migration',
        );
      } finally {
        restored.dispose();
      }
    },
  );

  for (final change in ['missing', 'duplicate', 'wrong_item', 'wrong_study']) {
    test('new binding event $change is rejected', () async {
      edit(current, (db) {
        const predicate =
            "json_extract(payload,'\$.type')='study.bind' AND json_extract(payload,'\$.binding.local_id')=?";
        if (change == 'missing') {
          db.execute('DELETE FROM v2_mutations WHERE $predicate', [added]);
        } else if (change == 'duplicate') {
          db.execute(
            "INSERT INTO v2_mutations(event_id,payload) SELECT 'duplicate',payload FROM v2_mutations WHERE $predicate",
            [added],
          );
        } else {
          final key = change == 'wrong_item' ? 'book_item_id' : 'study_id';
          db.execute(
            "UPDATE v2_mutations SET payload=json_set(payload,'\$.binding.$key','bad-binding') WHERE $predicate",
            [added],
          );
        }
      });
      await expectLater(create(), throwsStateError);
    });
  }

  test('missing original binding cannot be hidden by a valid new item', () async {
    edit(current, (db) {
      db.execute(
        'DELETE FROM v2_overlays WHERE study_id=(SELECT study_id FROM v2_study_items WHERE local_id=1)',
      );
      db.execute('DELETE FROM v2_app_word_refs WHERE word_id=1');
      db.execute('DELETE FROM v2_study_items WHERE local_id=1');
    });
    await expectLater(create(), throwsStateError);
    expect(
      root.listSync().where((d) => p.basename(d.path).startsWith('.lr-')),
      isEmpty,
    );
  });

  test(
    'missing staging row cannot shrink original adoption inventory',
    () async {
      edit(
        current,
        (db) => db.execute(
          'DELETE FROM v2_shadow_content_rows WHERE old_word_id=1',
        ),
      );
      await expectLater(create(), throwsStateError);
    },
  );

  test(
    'new IDs cannot reuse the original deleted-ID high water mark',
    () async {
      edit(
        legacy,
        (db) => db.execute(
          "UPDATE sqlite_sequence SET seq=? WHERE name='words'",
          [added],
        ),
      );
      await expectLater(create(), throwsStateError);
    },
  );

  test(
    'old migrated words cannot be relabeled as new to bypass legacy evidence',
    () async {
      edit(
        current,
        (db) => db.execute(
          'UPDATE v2_study_items SET legacy_word_id=NULL WHERE local_id=1',
        ),
      );
      await expectLater(create(), throwsStateError);
    },
  );

  test(
    'a later restoration trigger cannot corrupt an earlier restored word',
    () async {
      edit(
        current,
        (db) => db.execute(
          "CREATE TRIGGER corrupt_prior AFTER INSERT ON word_fields WHEN NEW.word_id=2 BEGIN UPDATE word_fields SET opaque=x'01' WHERE word_id=1; END",
        ),
      );
      await expectLater(create(), throwsStateError);
      final staged = root.listSync().whereType<Directory>().singleWhere(
        (d) => p.basename(d.path).startsWith('.lr-'),
      );
      edit(p.join(staged.path, 'application.sqlite'), (db) {
        expect(
          db.select('SELECT 1 FROM word_fields WHERE word_id IN (1,2)'),
          isEmpty,
        );
        expect(
          db.select("SELECT 1 FROM sqlite_master WHERE name='v2_content_meta'"),
          hasLength(1),
        );
      });
    },
  );

  test('preparation cannot inject fields into a new canonical item', () async {
    edit(
      current,
      (db) => db.execute(
        "CREATE TRIGGER inject_new AFTER INSERT ON word_fields WHEN NEW.word_id=2 BEGIN INSERT INTO word_fields(word_id,field_key,field_label,field_value_json,sort_order) VALUES($added,'meaning','meaning','\"wrong\"',0); END",
      ),
    );
    await expectLater(create(), throwsStateError);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_session_ledger_schema.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_practice_content_store_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_materialization_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_rollback_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_rollback_practice_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import 'support/lexicon_shadow_process_fixture.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Map<String, Object?> fixture;
  late String legacy, current, content;
  late int book, first;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('lrb-');
    fixture = await createShadowProcessFixture(
      root.path,
      configureSource: (app) {
        final db = app.isolatedConnection;
        db.execute('ALTER TABLE word_fields ADD COLUMN unknown_value BLOB');
        db.execute("UPDATE word_fields SET unknown_value=x'00ff81'");
        db.execute('ALTER TABLE word_fields ADD COLUMN unknown_text TEXT');
        db.execute("UPDATE word_fields SET unknown_text=CAST(x'80ff' AS TEXT)");
        db.execute(
          "CREATE TABLE v2_unrelated(value BLOB); INSERT INTO v2_unrelated VALUES(x'0080ff')",
        );
      },
    );
    legacy = fixture['source'] as String;
    book = fixture['book'] as int;
    first = (fixture['ids'] as List<int>).first;
    final job = fixture['job'] as String;
    await resumeLexiconShadowAdoptionV2(job);
    current = p.join(job, 'application.sqlite');
    content = p.join(job, 'content');
    final app = await AppDatabaseService.openIsolated(current);
    final catalog = await LexiconApplicationCatalogV2.open(app, content);
    try {
      final summary = app.getWordsLite(book).first;
      final draft = await catalog.loadEditDraft(summary);
      await catalog.saveOverlay(
        summary: summary,
        expectedContentRevision: draft.upstream.revision,
        expectedOverlayVersion: draft.overlayVersion,
        operations: [
          ...draft.operations,
          LexiconOverlayOp.set(['lemma'], 'edited-after-migration'),
        ],
        eventId: 'rollback-edit',
      );
      final db = app.isolatedConnection;
      preparePracticeSessionLedger(db);
      db.execute(
        "INSERT INTO practice_sessions VALUES('done','history','[]',0,0,0)",
      );
      db.execute(
        "INSERT INTO practice_session_recovery VALUES('done',2,'{}','{}','completed','t','t')",
      );
      db.execute('INSERT INTO progress(word_id,times_correct) VALUES(?,11)', [
        first,
      ]);
      db.execute(
        "INSERT INTO notes(title,content) VALUES('after migration','retain me')",
      );
      db.execute(
        "INSERT INTO settings(key,value) VALUES('rollback_private','retain credential')",
      );
      db.execute(
        "INSERT INTO wordbooks(name,path) VALUES('new legacy','fixture:new')",
      );
      app.addWord(
        db.lastInsertRowId,
        const WordEntryPayload(
          word: 'new-legacy-word',
          fields: [
            WordFieldItem(
              key: 'meaning',
              label: 'meaning',
              value: 'new meaning',
            ),
          ],
        ),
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

  Future<String> create({Future<void> Function(int)? onWord}) async =>
      (await createLexiconLegacyRollbackInWorkerV2(
        legacyCheckpointPath: legacy,
        currentCheckpointPath: current,
        outputRoot: root.path,
        fieldLabel: (key) => key,
        onWord: onWord,
      )).directory;

  test(
    'complete new legacy candidate retains edits, original fields and other domains',
    () async {
      final originalSha = digest(legacy), currentSha = digest(current);
      late List<List<Object?>> oldFields;
      edit(legacy, (db) {
        oldFields = db
            .select(
              'SELECT id,word_id,unknown_value FROM word_fields ORDER BY id',
            )
            .map((r) => r.values.toList())
            .toList();
      });
      final directory = await create();
      final target = p.join(directory, 'application.sqlite');
      expect(digest(legacy), originalSha);
      expect(digest(current), currentSha);
      expect(digest(p.join(directory, 'legacy.sqlite')), originalSha);
      expect(digest(p.join(directory, 'canonical.sqlite')), currentSha);
      final manifest =
          jsonDecode(
                File(p.join(directory, 'rollback.json')).readAsStringSync(),
              )
              as Map;
      expect(manifest['converted_words'], 2);
      expect(manifest['switch_allowed'], false);
      var app = await AppDatabaseService.openIsolated(target);
      try {
        final db = app.isolatedConnection;
        final word = app.hydrateWordEntry(
          app.getWordsLiteByIds(book, [first]).single,
        )!;
        expect(word.word, 'edited-after-migration');
        expect(
          readLexiconLegacyMaterializationV2(
            payload: word.toPayload(),
            localId: first,
          ).binding.studyId,
          word.entryUid,
        );
        expect(
          db
              .select(
                'SELECT id,word_id,unknown_value FROM word_fields WHERE word_id IN (?,?) ORDER BY id',
                fixture['ids'] as List<int>,
              )
              .map((r) => r.values.toList())
              .toList(),
          oldFields,
        );
        expect(
          db
              .select('SELECT times_correct FROM progress WHERE word_id=?', [
                first,
              ])
              .single
              .values,
          [11],
        );
        expect(
          db
              .select("SELECT content FROM notes WHERE title='after migration'")
              .single
              .values,
          ['retain me'],
        );
        expect(
          db
              .select("SELECT value FROM settings WHERE key='rollback_private'")
              .single
              .values,
          ['retain credential'],
        );
        expect(db.select('SELECT hex(value) FROM v2_unrelated').single.values, [
          '0080FF',
        ]);
        expect(
          db.select("SELECT 1 FROM words WHERE word='new-legacy-word'"),
          hasLength(1),
        );
        expect(
          db.select("SELECT 1 FROM sqlite_master WHERE name='v2_content_meta'"),
          isEmpty,
        );
        expect(
          db
              .select(
                'SELECT hex(unknown_text) FROM word_fields WHERE word_id=?',
                [first],
              )
              .single
              .values,
          ['80FF'],
        );
        expect(
          db
              .select(
                "SELECT status FROM practice_session_recovery WHERE session_id='done'",
              )
              .single
              .values,
          ['completed'],
        );
        app.updateWord(
          wordbookId: book,
          sourceWordId: first,
          sourceWord: word.word,
          payload: word.toPayload().copyWith(word: 'old-model-edit'),
        );
      } finally {
        app.dispose();
      }
      app = await AppDatabaseService.openIsolated(target);
      try {
        expect(
          app.getWordsLiteByIds(book, [first]).single.word,
          'old-model-edit',
        );
      } finally {
        app.dispose();
      }
    },
  );

  test(
    'partial conversion remains private and is refused by native open',
    () async {
      final before = digest(current);
      await expectLater(
        create(
          onWord: (count) async {
            if (count == 1) throw StateError('injected');
          },
        ),
        throwsStateError,
      );
      expect(
        root.listSync().where((f) => p.basename(f.path).startsWith('lr-')),
        isEmpty,
      );
      final staged = root.listSync().whereType<Directory>().singleWhere(
        (d) => p.basename(d.path).startsWith('.lr-'),
      );
      await expectLater(
        AppDatabaseService.openIsolated(
          p.join(staged.path, 'application.sqlite'),
        ),
        throwsStateError,
      );
      expect(digest(current), before);
    },
  );

  test(
    'wrong original checkpoint refuses before producing a candidate',
    () async {
      edit(
        legacy,
        (db) => db.execute("UPDATE word_fields SET unknown_value=x'02'"),
      );
      await expectLater(create(), throwsStateError);
      expect(
        root.listSync().where((f) => p.basename(f.path).startsWith('.lr-')),
        isEmpty,
      );
    },
  );

  test('unknown view or foreign key dependency on v2 state is refused', () async {
    edit(
      current,
      (db) => db.execute(
        'CREATE VIEW external_view AS SELECT * FROM v2_study_items',
      ),
    );
    await expectLater(create(), throwsStateError);
    edit(
      current,
      (db) => db.execute(
        'DROP VIEW external_view; CREATE TABLE external_relation(study_id TEXT REFERENCES v2_study_items(study_id))',
      ),
    );
    await expectLater(create(), throwsStateError);
  });

  test(
    'field identity collision does not overwrite a newly created legacy field',
    () async {
      edit(
        current,
        (db) =>
            db.execute('UPDATE word_fields SET id=(SELECT min(id) FROM words)'),
      );
      final before = digest(current);
      await expectLater(create(), throwsA(isA<SqliteException>()));
      expect(digest(current), before);
    },
  );

  test('restoration trigger side effects roll back the preparation', () async {
    edit(
      current,
      (db) => db.execute(
        "CREATE TRIGGER unrelated_side_effect AFTER INSERT ON word_fields BEGIN UPDATE notes SET content='bad'; END",
      ),
    );
    await expectLater(create(), throwsStateError);
    final staged = root.listSync().whereType<Directory>().singleWhere(
      (d) => p.basename(d.path).startsWith('.lr-'),
    );
    edit(p.join(staged.path, 'application.sqlite'), (db) {
      expect(
        db
            .select("SELECT content FROM notes WHERE title='after migration'")
            .single
            .values,
        ['retain me'],
      );
      expect(
        db.select("SELECT 1 FROM sqlite_master WHERE name='v2_content_meta'"),
        hasLength(1),
      );
    });
  });

  test(
    'missing original identity and changed field schema are refused',
    () async {
      edit(
        current,
        (db) => db.execute(
          'UPDATE v2_study_items SET legacy_word_id=NULL WHERE local_id=?',
          [first],
        ),
      );
      await expectLater(create(), throwsStateError);
      edit(current, (db) {
        db.execute('UPDATE v2_study_items SET legacy_word_id=local_id');
        db.execute('ALTER TABLE word_field_media ADD COLUMN later_column TEXT');
      });
      await expectLater(create(), throwsStateError);
    },
  );

  test(
    'source journal appearing during conversion prevents publication',
    () async {
      await expectLater(
        create(
          onWord: (count) async {
            if (count == 1) {
              await File('$current-journal').writeAsString('unsealed');
            }
          },
        ),
        throwsStateError,
      );
      expect(
        root.listSync().where((d) => p.basename(d.path).startsWith('lr-')),
        isEmpty,
      );
    },
  );

  test(
    'staged package changed between words is rejected before reuse',
    () async {
      final progress = <int>[];
      await expectLater(
        create(
          onWord: (count) async {
            progress.add(count);
            final staging = root.listSync().whereType<Directory>().singleWhere(
              (d) => p.basename(d.path).startsWith('.lr-'),
            );
            final package = Directory(p.join(staging.path, 'content'))
                .listSync(recursive: true)
                .whereType<File>()
                .singleWhere((f) => p.basename(f.path) == 'content.sqlite');
            await package.writeAsBytes([0], mode: FileMode.append, flush: true);
          },
        ),
        throwsA(isA<FormatException>()),
      );
      expect(progress, [1]);
      expect(
        root.listSync().where((d) => p.basename(d.path).startsWith('lr-')),
        isEmpty,
      );
    },
  );

  test(
    'corrupt package leaves a building candidate that native open rejects',
    () async {
      final files = Directory(content)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => p.basename(f.path) == 'content.sqlite');
      await files.single.writeAsBytes([0, 1, 2]);
      await expectLater(create(), throwsA(isA<FormatException>()));
      final staged = root.listSync().whereType<Directory>().singleWhere(
        (d) => p.basename(d.path).startsWith('.lr-'),
      );
      await expectLater(
        AppDatabaseService.openIsolated(
          p.join(staged.path, 'application.sqlite'),
        ),
        throwsStateError,
      );
    },
  );

  test(
    'published candidate moved to another path cannot bypass publication binding',
    () async {
      final directory = await create();
      final moved = await File(
        p.join(directory, 'application.sqlite'),
      ).copy(p.join(root.path, 'moved.sqlite'));
      await expectLater(
        AppDatabaseService.openIsolated(moved.path),
        throwsStateError,
      );
    },
  );

  test(
    'frozen media survives offline inputs with its original row identity',
    () async {
      final mediaRoot = await Directory(p.join(root.path, 'mf')).create();
      final original = File(p.join(mediaRoot.path, 'voice.dat'));
      final bytes = [0, 255, 128, 4, 7];
      await original.writeAsBytes(bytes);
      final mediaFixture = await createShadowProcessFixture(
        mediaRoot.path,
        media: const [
          WordFieldMediaItem(
            type: WordFieldMediaType.audio,
            source: 'relative/voice.mp3',
            label: 'voice',
          ),
        ],
        configureSource: (app) {
          app.isolatedConnection.execute(
            'ALTER TABLE word_field_media ADD COLUMN opaque BLOB',
          );
          app.isolatedConnection.execute(
            "UPDATE word_field_media SET opaque=x'ff0080'",
          );
        },
        mediaClaims: (db) async {
          final claims = File(p.join(mediaRoot.path, 'media.jsonl'));
          await claims.writeAsString(
            db
                .select('SELECT id FROM word_field_media')
                .map(
                  (r) =>
                      '${jsonEncode({'media_id': r['id'], 'path': original.path, 'sha256': sha256.convert(bytes).toString(), 'bytes': bytes.length})}\n',
                )
                .join(),
          );
          return claims.path;
        },
      );
      legacy = mediaFixture['source'] as String;
      final job = mediaFixture['job'] as String;
      current = p.join(job, 'application.sqlite');
      await resumeLexiconShadowAdoptionV2(job);
      final currentApp = await AppDatabaseService.openIsolated(current);
      final catalog = await LexiconApplicationCatalogV2.open(
        currentApp,
        p.join(job, 'content'),
      );
      final pin = await catalog.capturePracticeContent(
        wordbookId: mediaFixture['book'] as int,
        orderedIds: [1, 2, 1],
      );
      await catalog.close();
      currentApp.dispose();
      seal(legacy);
      seal(current);
      final result = await createLexiconLegacyRollbackV2(
        legacyCheckpointPath: legacy,
        currentCheckpointPath: current,
        outputRoot: root.path,
        fieldLabel: (key) => key,
      );
      await original.rename('${original.path}.offline');
      await Directory(
        p.join(job, 'content'),
      ).rename(p.join(job, 'content.offline'));
      expect(
        (await verifyLexiconLegacyRollbackV2(result.directory)).convertedWords,
        2,
      );
      final frozen = await LexiconRollbackPracticeV2.open(result.directory);
      try {
        final page = frozen.page(
          pin.id,
          offset: 0,
          limit: 3,
          fieldLabel: (key) => key,
        );
        expect(page.map((p) => p.word.id), [1, 2, 1]);
        for (final item in page) {
          final path = item.word.fields.single.media.single.source;
          expect(p.isWithin(result.directory, path), isTrue);
          expect(File(path).readAsBytesSync(), bytes);
        }
      } finally {
        frozen.close();
      }
      final app = await AppDatabaseService.openIsolated(result.databasePath);
      try {
        final rows = app.isolatedConnection.select(
          'SELECT id,media_source,hex(opaque) AS opaque FROM word_field_media ORDER BY id',
        );
        expect(rows.map((r) => r['id']), [1, 2]);
        expect(rows.map((r) => r['opaque']), ['FF0080', 'FF0080']);
        for (final row in rows) {
          expect(
            p.isWithin(result.directory, row['media_source'] as String),
            isTrue,
          );
          expect(File(row['media_source'] as String).readAsBytesSync(), bytes);
        }
        final words = app.getWordsLite(mediaFixture['book'] as int);
        expect(
          app.hydrateWordEntry(words.first)!.fields.single.media.single.source,
          rows.first['media_source'],
        );
      } finally {
        app.dispose();
      }
    },
  );

  test(
    'sealed artifact verifier rejects changed target and missing archive',
    () async {
      final directory = await create();
      expect(
        (await verifyLexiconLegacyRollbackV2(directory)).convertedWords,
        2,
      );
      edit(
        p.join(directory, 'application.sqlite'),
        (db) => db.execute("UPDATE notes SET content='changed after creation'"),
      );
      await expectLater(
        verifyLexiconLegacyRollbackV2(directory),
        throwsStateError,
      );
      final fresh = await create();
      await File(
        p.join(fresh, 'canonical.sqlite'),
      ).rename(p.join(fresh, 'canonical.offline'));
      await expectLater(verifyLexiconLegacyRollbackV2(fresh), throwsStateError);
    },
  );

  test(
    'unbound canonical practice content is preserved in the frozen store',
    () async {
      edit(current, (db) {
        LexiconPracticeContentStoreV2(db);
      });
      LexiconPracticeContentStoreV2.capture(current, book, [first]);
      seal(current);
      final directory = await create();
      expect(File(p.join(directory, 'practice.sqlite')).existsSync(), isTrue);
      await verifyLexiconLegacyRollbackV2(directory);
    },
  );

  test(
    'legacy collection copy keeps its independent identity and learning state',
    () async {
      final copyRoot = await Directory(p.join(root.path, 'copies')).create();
      late int copyId, favorites, sourceId;
      final copied = await createShadowProcessFixture(
        copyRoot.path,
        configureSource: (app) {
          final db = app.isolatedConnection;
          sourceId =
              db.select('SELECT min(id) n FROM words').single['n'] as int;
          favorites =
              db
                      .select(
                        "SELECT id FROM wordbooks WHERE path='builtin:favorites'",
                      )
                      .single['id']
                  as int;
          app.addWord(
            favorites,
            const WordEntryPayload(
              word: 'independent-copy',
              entryUid: 'old-copy',
              fields: [
                WordFieldItem(
                  key: 'meaning',
                  label: 'meaning',
                  value: 'copy meaning',
                ),
              ],
            ),
          );
          copyId = db.select('SELECT max(id) n FROM words').single['n'] as int;
          db.execute(
            'INSERT INTO progress(word_id,times_correct) VALUES(?,3),(?,7)',
            [sourceId, copyId],
          );
        },
      );
      legacy = copied['source'] as String;
      final job = copied['job'] as String;
      await resumeLexiconShadowAdoptionV2(job);
      current = p.join(job, 'application.sqlite');
      final app = await AppDatabaseService.openIsolated(current);
      final catalog = await LexiconApplicationCatalogV2.open(
        app,
        p.join(job, 'content'),
      );
      await catalog.close();
      app.dispose();
      seal(legacy);
      seal(current);
      final result = await create();
      final restored = await AppDatabaseService.openIsolated(
        p.join(result, 'application.sqlite'),
      );
      try {
        final word = restored.hydrateWordEntry(
          restored.getWordsLite(favorites).single,
        )!;
        expect(word.id, copyId);
        expect(word.entryUid, 'old-copy');
        expect(word.meaning, 'copy meaning');
        expect(
          restored.isolatedConnection
              .select(
                'SELECT word_id,times_correct FROM progress ORDER BY word_id',
              )
              .map((r) => r.values.toList()),
          [
            [sourceId, 3],
            [copyId, 7],
          ],
        );
      } finally {
        restored.dispose();
      }
    },
  );

  for (final status in ['active', 'paused']) {
    test('$status practice state is refused', () async {
      edit(
        current,
        (db) => db.execute(
          "INSERT INTO practice_session_recovery VALUES('s',2,'{}','{}',?,'t','t')",
          [status],
        ),
      );
      await expectLater(create(), throwsStateError);
    });
  }
  test('orphan outbox and invalid retirement generation are refused', () async {
    edit(
      current,
      (db) => db.execute("INSERT INTO practice_task_outbox VALUES('s',0,'{}')"),
    );
    await expectLater(create(), throwsFormatException);
    edit(
      current,
      (db) => db.execute(
        'DELETE FROM practice_task_outbox; INSERT INTO v2_app_retired_words SELECT word_id,2 FROM v2_app_word_refs LIMIT 1',
      ),
    );
    await expectLater(create(), throwsStateError);
  });
  test(
    'reference collection remains bound to the original study identity',
    () async {
      final app = await AppDatabaseService.openIsolated(current);
      final catalog = await LexiconApplicationCatalogV2.open(app, content);
      late int favorites;
      try {
        favorites =
            app.isolatedConnection
                    .select(
                      "SELECT id FROM wordbooks WHERE path='builtin:favorites'",
                    )
                    .single['id']
                as int;
        app.upsertWord(
          favorites,
          app.getWordsLiteByIds(book, [first]).single.toPayload(),
        );
      } finally {
        await catalog.close();
        app.dispose();
      }
      seal(current);
      final result = await create();
      final restored = await AppDatabaseService.openIsolated(
        p.join(result, 'application.sqlite'),
      );
      try {
        expect(restored.getWordsLite(favorites).single.id, first);
      } finally {
        restored.dispose();
      }
    },
  );
}

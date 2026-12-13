import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_package_manifest_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_shadow_mapping_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_audit_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import 'support/lexicon_package_fixture.dart';
import 'support/lexicon_update_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, output;
  late AppDatabaseService source;
  late Database db;
  late LexiconPackageFixture fixture;
  late int book;
  late List<int> ids;
  late String job;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  Future<String> buildJob() async {
    final prepared = await runLexiconShadowPreparationV2(
      sourcePath: source.dbPath,
      outputRoot: output.path,
    );
    final claims = <Map<String, Object?>>[];
    db.execute('BEGIN');
    try {
      for (var i = 0; i < ids.length; i++) {
        claims.add({
          'old_word_id': ids[i],
          'legacy_sha256': archiveShadowLegacyWordV2(db, ids[i], (_) {}),
          'item_id': fixture.items[i]['item_id'],
          'evidence': 'explicit-batch-fixture',
        });
      }
    } finally {
      db.execute('ROLLBACK');
    }
    final file = File(p.join(root.path, 'claims.jsonl'));
    await file.writeAsString(claims.map((c) => '${jsonEncode(c)}\n').join());
    final mapping = await runLexiconShadowMappingV2(
      preparationDirectory: prepared.directory,
      outputRoot: output.path,
      claimsPath: file.path,
      books: [
        LexiconShadowBookSelectionV2(
          oldBookId: book,
          directory: fixture.root.path,
          packageId: (await LexiconPackageManifestV2.read(
            fixture.root.path,
          )).packageId,
        ),
      ],
    );
    final stage = await createLexiconShadowContentV2(
      mappingDirectory: mapping.directory,
      outputRoot: output.path,
    );
    await resumeLexiconShadowContentV2(stage.directory);
    return (await createLexiconShadowAdoptionV2(
      contentDirectory: stage.directory,
      outputRoot: output.path,
    )).directory;
  }

  T inspect<T>(T Function(Database target) action) {
    final target = sqlite3.open(p.join(job, 'application.sqlite'));
    try {
      return action(target);
    } finally {
      target.dispose();
    }
  }

  Future<void> interruptAfter(int processed) => expectLater(
    adoptLexiconShadowReferencesV2(
      job,
      batchSize: 1,
      onBatch: (_, n) async {
        if (n == processed) throw StateError('after-batch');
      },
    ),
    throwsStateError,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('shadow-batch-');
    output = await Directory(p.join(root.path, 'jobs')).create();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => root.path);
    AppLogService.instance.resetForTest();
    source = await AppDatabaseService.createIsolated(
      p.join(root.path, 'source.sqlite'),
    );
    db = source.isolatedConnection;
    db.execute(
      "INSERT INTO wordbooks(name,path) VALUES('batch','fixture:batch')",
    );
    book = db.lastInsertRowId;
    ids = [];
    for (var i = 0; i < 2; i++) {
      source.addWord(
        book,
        WordEntryPayload(
          word: 'word-$i',
          entryUid: 'old-$i',
          fields: [
            WordFieldItem(
              key: 'meaning',
              label: 'Meaning',
              value: 'meaning-$i',
            ),
          ],
        ),
      );
      ids.add(db.select('SELECT max(id) AS n FROM words').single['n'] as int);
    }
    db.execute('UPDATE words SET sort_index=id');
    final original = await LexiconPackageFixture.create(
      p.join(root.path, 'original'),
    );
    fixture = await createLexiconUpdateFixture(
      p.join(root.path, 'package'),
      original,
      [1, 2],
    );
    job = await buildJob();
  });
  tearDown(() async {
    source.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  test(
    'committed prefix stays inactive and resumes only the next word',
    () async {
      await interruptAfter(1);
      final firstEvents = inspect((target) {
        final row = target.select(
          'SELECT * FROM v2_shadow_adoption_books WHERE old_book_id=?',
          [book],
        ).single;
        expect([row['status'], row['processed']], ['writing', 1]);
        expect(
          target.select('SELECT * FROM v2_content_packages'),
          hasLength(1),
        );
        expect(target.select('SELECT * FROM v2_active_content'), isEmpty);
        expect(target.select('SELECT * FROM v2_app_books'), isEmpty);
        expect(
          target
              .select('SELECT word_id FROM v2_app_word_refs')
              .single['word_id'],
          ids.first,
        );
        expect(
          target.select('SELECT word_id FROM word_fields').single['word_id'],
          ids.last,
        );
        return target
            .select('SELECT * FROM v2_mutations ORDER BY sequence')
            .map((r) => r.values.toList())
            .toList();
      });
      final file = File(p.join(job, 'application.sqlite'));
      final before = await file.readAsBytes();
      await expectLater(
        AppDatabaseService.openIsolated(file.path),
        throwsStateError,
      );
      expect(await file.readAsBytes(), before);
      final visited = <int>[];
      final result = await adoptLexiconShadowReferencesV2(
        job,
        batchSize: 1,
        onWord: visited.add,
      );
      expect(visited, [ids.last]);
      expect(result.adoptedWords, 2);
      inspect(
        (target) => expect(
          target
              .select('SELECT * FROM v2_mutations ORDER BY sequence LIMIT 2')
              .map((r) => r.values.toList())
              .toList(),
          firstEvents,
        ),
      );
      final app = await AppDatabaseService.openIsolated(file.path);
      final catalog = await LexiconApplicationCatalogV2.open(
        app,
        p.join(job, 'content'),
      );
      try {
        expect(
          (await catalog.hydrate(
            app.getWordsLite(book).first,
            fieldLabel: (k) => k,
          ))!.displayMeaning,
          contains('meaning-0'),
        );
      } finally {
        await catalog.close();
        app.dispose();
      }
    },
  );

  test('failure in a later batch preserves earlier committed work', () async {
    await expectLater(
      adoptLexiconShadowReferencesV2(
        job,
        batchSize: 1,
        onWord: (id) {
          if (id == ids.last) throw StateError('second-batch-fault');
        },
      ),
      throwsStateError,
    );
    inspect((target) {
      expect(
        target.select(
          'SELECT processed FROM v2_shadow_adoption_books WHERE old_book_id=?',
          [book],
        ).single['processed'],
        1,
      );
      expect(
        target.select('SELECT count(*) AS n FROM v2_mutations').single['n'],
        2,
      );
      expect(target.select('SELECT * FROM v2_active_content'), isEmpty);
    });
    expect(
      (await resumeLexiconShadowAdoptionV2(job, batchSize: 1)).adoptedWords,
      2,
    );
  });

  test(
    'reviewed scopes refuse an external commit before the next batch',
    () async {
      await expectLater(
        adoptLexiconShadowReferencesV2(
          job,
          batchSize: 1,
          onBatch: (_, n) async {
            if (n == 1) {
              inspect(
                (target) => target.execute(
                  "INSERT INTO notes(title,content) VALUES('external','write')",
                ),
              );
            }
          },
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'Reference adoption write scope changed',
          ),
        ),
      );
      inspect((target) {
        expect(
          target
              .select('SELECT word_id FROM v2_app_word_refs')
              .single['word_id'],
          ids.first,
        );
        expect(
          target.select('SELECT word_id FROM word_fields').single['word_id'],
          ids.last,
        );
        expect(target.select('SELECT * FROM v2_active_content'), isEmpty);
      });
    },
  );

  for (final sideEffect in ['trigger', 'foreign key']) {
    test(
      'unknown $sideEffect requires full batch audit and rolls back',
      () async {
        final id = ids.last;
        if (sideEffect == 'trigger') {
          db.execute('''
          CREATE TABLE custom_audit_value(id INTEGER PRIMARY KEY, value TEXT);
          INSERT INTO custom_audit_value VALUES(1,'original');
          CREATE TRIGGER custom_word_update AFTER UPDATE OF entry_uid ON words
          WHEN NEW.id=$id BEGIN
            UPDATE custom_audit_value SET value='changed' WHERE id=1;
          END
        ''');
        } else {
          db.execute('''
          CREATE TABLE custom_field_refs(
            field_id INTEGER PRIMARY KEY REFERENCES word_fields(id) ON DELETE CASCADE
          );
          INSERT INTO custom_field_refs SELECT id FROM word_fields WHERE word_id=$id;
        ''');
        }
        job = await buildJob();
        await expectLater(
          resumeLexiconShadowAdoptionV2(job, batchSize: 1),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'Unrelated application data changed during reference adoption',
            ),
          ),
        );
        inspect((target) {
          expect(
            target
                .select('SELECT word_id FROM v2_app_word_refs')
                .single['word_id'],
            ids.first,
          );
          expect(
            target.select('SELECT word_id FROM word_fields').single['word_id'],
            ids.last,
          );
          expect(target.select('SELECT * FROM notes'), isEmpty);
          if (sideEffect == 'trigger') {
            expect(
              target
                  .select('SELECT value FROM custom_audit_value')
                  .single['value'],
              'original',
            );
          }
          if (sideEffect == 'foreign key') {
            expect(
              target.select('SELECT * FROM custom_field_refs'),
              hasLength(1),
            );
          }
          expect(target.select('SELECT * FROM v2_active_content'), isEmpty);
        });
      },
    );
  }

  test(
    'all word batches can commit before book publication and recover',
    () async {
      await interruptAfter(2);
      inspect((target) {
        expect(target.select('SELECT * FROM v2_app_word_refs'), hasLength(2));
        expect(target.select('SELECT * FROM v2_active_content'), isEmpty);
        expect(target.select('SELECT * FROM v2_app_books'), isEmpty);
        expect(
          target.select('SELECT schema_version FROM wordbooks WHERE id=?', [
            book,
          ]).single['schema_version'],
          isNull,
        );
      });
      await expectLater(
        AppDatabaseService.openIsolated(p.join(job, 'application.sqlite')),
        throwsStateError,
      );
      final visited = <int>[];
      expect(
        (await adoptLexiconShadowReferencesV2(job, onWord: visited.add)).phase,
        'references_ready',
      );
      expect(visited, isEmpty);
    },
  );

  test(
    'publication failure rolls back pointer while retaining validated batches',
    () async {
      await expectLater(
        adoptLexiconShadowReferencesV2(
          job,
          batchSize: 1,
          onBatch: (_, n) async {
            if (n == 2) {
              inspect(
                (target) => target.execute(
                  "CREATE TRIGGER fail_publish BEFORE INSERT ON v2_app_books BEGIN SELECT RAISE(ABORT,'publish-fault'); END",
                ),
              );
            }
          },
        ),
        throwsA(isA<SqliteException>()),
      );
      inspect((target) {
        expect(target.select('SELECT * FROM v2_active_content'), isEmpty);
        expect(
          target.select('SELECT count(*) AS n FROM v2_mutations').single['n'],
          4,
        );
        target.execute('DROP TRIGGER fail_publish');
      });
      expect((await resumeLexiconShadowAdoptionV2(job)).adoptedWords, 2);
    },
  );

  test(
    'byte budget splits large records and can be increased after refusal',
    () async {
      db.execute('UPDATE word_fields SET field_value_json=?', [
        jsonEncode('x' * 6000),
      ]);
      job = await buildJob();
      await expectLater(
        resumeLexiconShadowAdoptionV2(job, batchByteLimit: 64 * 1024),
        throwsStateError,
      );
      inspect(
        (target) =>
            expect(target.select('SELECT * FROM v2_mutations'), isEmpty),
      );
      final batches = <int>[];
      final result = await adoptLexiconShadowReferencesV2(
        job,
        batchSize: 200,
        batchByteLimit: 256 * 1024,
        onBatch: (_, n) async {
          batches.add(n);
        },
      );
      expect(batches, [1, 2]);
      expect(result.adoptedWords, 2);
    },
  );

  test('invalid batch bounds reject before accessing any files', () async {
    for (final size in [0, 201]) {
      await expectLater(
        resumeLexiconShadowAdoptionV2('missing', batchSize: size),
        throwsArgumentError,
      );
    }
    for (final bytes in [0, 64 * 1024 - 1, 64 * 1024 * 1024 + 1]) {
      await expectLater(
        resumeLexiconShadowAdoptionV2('missing', batchByteLimit: bytes),
        throwsArgumentError,
      );
    }
  });

  test(
    'changed processed prefix cannot hide already-written identities',
    () async {
      await interruptAfter(1);
      inspect(
        (target) => target.execute(
          'UPDATE v2_shadow_adoption_books SET processed=0 WHERE old_book_id=?',
          [book],
        ),
      );
      await expectLater(resumeLexiconShadowAdoptionV2(job), throwsStateError);
    },
  );

  test(
    'catalog and native reinitialization reject incomplete artifact',
    () async {
      await resumeLexiconShadowAdoptionV2(job);
      final app = await AppDatabaseService.openIsolated(
        p.join(job, 'application.sqlite'),
      );
      app.isolatedConnection.execute(
        "UPDATE v2_shadow_adoption_meta SET phase='adopting'",
      );
      await expectLater(
        LexiconApplicationCatalogV2.open(app, p.join(job, 'content')),
        throwsStateError,
      );
      app.dispose();
      await expectLater(app.init(), throwsStateError);
      inspect(
        (target) => target.execute(
          "UPDATE v2_shadow_adoption_meta SET phase='references_ready'",
        ),
      );
      await app.init();
      app.dispose();
    },
  );

  test('unpromised v1 jobs are rejected without automatic mutation', () async {
    final file = File(p.join(job, 'adoption.json'));
    final manifest = jsonDecode(await file.readAsString()) as Map;
    manifest['format'] = 'lexicon.shadow-adoption.v1';
    manifest['rules'] = 'legacy-reference-adoption.v1';
    await file.writeAsString(jsonEncode(manifest));
    final before = await File(p.join(job, 'application.sqlite')).readAsBytes();
    await expectLater(resumeLexiconShadowAdoptionV2(job), throwsStateError);
    expect(await File(p.join(job, 'application.sqlite')).readAsBytes(), before);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_package_manifest_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_shadow_content_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_shadow_mapping_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_shadow_preparation_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_writer_ownership.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_audit_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import 'support/lexicon_package_fixture.dart';
import 'support/lexicon_update_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, output;
  late AppDatabaseService app;
  late Database db;
  late LexiconPackageFixture fixture;
  late LexiconShadowPreparationV2 prepared;
  late LexiconShadowMappingV2 mapping;
  late List<int> ids;
  late int book;
  var defaultRequests = 0;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  Future<void> mapInput() async {
    prepared = await runLexiconShadowPreparationV2(
      sourcePath: app.dbPath,
      outputRoot: output.path,
    );
    final claims = <Map<String, Object?>>[];
    db.execute('BEGIN');
    try {
      for (var i = 0; i < 2; i++) {
        claims.add({
          'old_word_id': ids[i],
          'legacy_sha256': archiveShadowLegacyWordV2(db, ids[i], (_) {}),
          'item_id': fixture.items[i]['item_id'],
          'evidence': 'reviewed-test-identity',
        });
      }
    } finally {
      db.execute('ROLLBACK');
    }
    final file = File(p.join(root.path, 'claims.jsonl'));
    await file.writeAsString(claims.map((c) => '${jsonEncode(c)}\n').join());
    mapping = await runLexiconShadowMappingV2(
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
  }

  Future<LexiconShadowContentV2> create() => createLexiconShadowContentV2(
    mappingDirectory: mapping.directory,
    outputRoot: output.path,
  );

  T inspect<T>(String directory, T Function(Database target) read) {
    final target = sqlite3.open(p.join(directory, 'application.sqlite'));
    try {
      return read(target);
    } finally {
      target.dispose();
    }
  }

  List<Map<String, Object?>> rows(String directory) => inspect(
    directory,
    (target) => target
        .select('SELECT * FROM v2_shadow_content_rows ORDER BY old_word_id')
        .map((r) => Map<String, Object?>.from(r))
        .toList(),
  );

  Future<void> interruptAfter(String directory, int count) => expectLater(
    stageLexiconShadowContentV2(
      directory,
      batchSize: 1,
      onCheckpoint: (n) async {
        if (n == count) throw StateError('after-commit-fault');
      },
    ),
    throwsStateError,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('shadow-content-');
    output = await Directory(p.join(root.path, 'jobs')).create();
    defaultRequests = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          defaultRequests++;
          return root.path;
        });
    AppLogService.instance.resetForTest();
    app = await AppDatabaseService.createIsolated(
      p.join(root.path, 'app.sqlite'),
    );
    db = app.isolatedConnection;
    db.execute("INSERT INTO wordbooks(name,path) VALUES('one','fixture:one')");
    book = db.lastInsertRowId;
    final special = app
        .getWordbooks()
        .singleWhere((b) => b.path == 'builtin:favorites')
        .id;
    ids = [];
    for (var i = 0; i < 3; i++) {
      app.addWord(
        i == 2 ? special : book,
        WordEntryPayload(
          word: 'personal-$i',
          entryUid: 'uid-$i',
          fields: const [
            WordFieldItem(
              key: 'meaning',
              label: 'Meaning',
              value: '个人释义',
              media: [
                WordFieldMediaItem(
                  type: WordFieldMediaType.audio,
                  source: 'file:missing.mp3',
                ),
              ],
            ),
          ],
        ),
      );
      ids.add(db.select('SELECT max(id) AS n FROM words').single['n'] as int);
    }
    db.execute('INSERT INTO progress(word_id,times_correct) VALUES(?,7)', [
      ids.first,
    ]);
    db.execute("INSERT INTO notes(title,content) VALUES('keep','private')");
    db.execute(
      'CREATE TABLE custom_blob(k TEXT PRIMARY KEY,v BLOB) WITHOUT ROWID',
    );
    db.execute("INSERT INTO custom_blob VALUES('x',x'00ff80')");
    final original = await LexiconPackageFixture.create(
      p.join(root.path, 'original'),
    );
    fixture = await createLexiconUpdateFixture(
      p.join(root.path, 'package'),
      original,
      [1, 2],
    );
    await mapInput();
  });

  tearDown(() async {
    app.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  test(
    'full copy stages explicit identities without modifying legacy data or activating',
    () async {
      final originals = {
        for (final path in [
          app.dbPath,
          p.join(prepared.directory, 'baseline.sqlite'),
          p.join(prepared.directory, 'shadow.sqlite'),
          p.join(mapping.directory, 'mapping.sqlite'),
        ])
          path: await File(path).readAsBytes(),
      };
      final job = await create();
      expect(job.phase, 'initialized');
      expect(job.processed, 0);
      final result = await resumeLexiconShadowContentV2(
        job.directory,
        batchSize: 2,
      );
      expect(result.phase, 'content_staged');
      expect(
        [
          result.total,
          result.processed,
          result.converted,
          result.quarantined,
          result.mediaReferences,
        ],
        [3, 3, 2, 1, 2],
      );
      final staged = rows(job.directory);
      expect(staged.map((r) => r['old_word_id']), ids);
      expect(staged.last['reason'], 'collection_origin_unproven');
      final ledger = sqlite3.open(p.join(mapping.directory, 'mapping.sqlite'));
      try {
        expect(
          staged.map((r) => r['study_id']),
          ledger
              .select('SELECT study_id FROM words ORDER BY old_word_id')
              .map((r) => r['study_id']),
        );
      } finally {
        ledger.dispose();
      }
      inspect(job.directory, (target) {
        expect(
          target
              .select('SELECT times_correct FROM progress')
              .single
              .values
              .single,
          7,
        );
        expect(
          target.select('SELECT content FROM notes').single.values.single,
          'private',
        );
        expect(
          target.select('SELECT v FROM custom_blob').single.values.single,
          [0, 255, 128],
        );
        expect(target.select('SELECT * FROM v2_content_packages'), isEmpty);
        expect(target.select('SELECT * FROM v2_active_content'), isEmpty);
      });
      for (final original in originals.entries) {
        expect(await File(original.key).readAsBytes(), original.value);
      }
      expect(defaultRequests, 0);
      expect(
        await File(
          p.join(job.directory, 'application.sqlite.practice-owner.sqlite'),
        ).exists(),
        isTrue,
      );
    },
  );

  test('failure inside a batch rolls back all rows and cursor', () async {
    final job = await create();
    await expectLater(
      stageLexiconShadowContentV2(
        job.directory,
        batchSize: 2,
        onRow: (id) async {
          if (id == ids[1]) throw StateError('inside-tx');
        },
      ),
      throwsStateError,
    );
    expect(rows(job.directory), isEmpty);
    inspect(
      job.directory,
      (target) => expect(
        target
            .select('SELECT processed FROM v2_shadow_content_meta')
            .single
            .values
            .single,
        0,
      ),
    );
    expect((await resumeLexiconShadowContentV2(job.directory)).processed, 3);
  });

  test(
    'committed checkpoint resumes next identity and completion is repeatable',
    () async {
      final job = await create();
      await interruptAfter(job.directory, 1);
      final first = rows(job.directory).single;
      final visited = <int>[];
      await stageLexiconShadowContentV2(
        job.directory,
        batchSize: 1,
        onRow: (id) async {
          visited.add(id);
        },
      );
      expect(visited, ids.skip(1));
      expect(rows(job.directory).first, first);
      final before = rows(job.directory);
      expect(
        (await resumeLexiconShadowContentV2(job.directory)).phase,
        'content_staged',
      );
      expect(rows(job.directory), before);
    },
  );

  test(
    'last committed batch still needs final validation before completion',
    () async {
      final job = await create();
      await interruptAfter(job.directory, 3);
      inspect(
        job.directory,
        (target) => expect(
          target
              .select('SELECT phase FROM v2_shadow_content_meta')
              .single
              .values
              .single,
          'staging',
        ),
      );
      expect(
        (await resumeLexiconShadowContentV2(job.directory)).phase,
        'content_staged',
      );
    },
  );

  test(
    'frozen package and identity work after original directories go offline',
    () async {
      final job = await create();
      await fixture.root.rename(p.join(root.path, 'package-offline'));
      await Directory(mapping.directory).rename('${mapping.directory}-offline');
      expect((await resumeLexiconShadowContentV2(job.directory)).converted, 2);
    },
  );

  test(
    'ambiguous legacy content is quarantined without skipping later rows',
    () async {
      db.execute(
        "UPDATE word_fields SET field_value_json='[1,2]' WHERE word_id=?",
        [ids.first],
      );
      await mapInput();
      final job = await create();
      final result = await resumeLexiconShadowContentV2(job.directory);
      expect(result.converted, 1);
      final first = rows(job.directory).first;
      expect(first['reason'], 'conversion_rejected');
      expect(first['reason_detail'], isNotEmpty);
      expect(first['base_json'], isNull);
      expect(rows(job.directory)[1]['status'], 'converted');
    },
  );

  test(
    'missing declared gloss language quarantines instead of relabeling',
    () async {
      db.execute('UPDATE word_fields SET field_value_json=? WHERE word_id=?', [
        jsonEncode({'language': 'de', 'text': 'Geschenk'}),
        ids.first,
      ]);
      await mapInput();
      final job = await create();
      await resumeLexiconShadowContentV2(job.directory);
      expect(
        rows(job.directory).first['reason'],
        'book_gloss_language_missing',
      );
    },
  );

  for (final mutation in [
    "UPDATE notes SET content='changed'",
    "UPDATE custom_blob SET v=x'01'",
    'CREATE INDEX unexpected_index ON notes(title)',
    'UPDATE v2_shadow_content_meta SET cursor=999',
    "UPDATE v2_shadow_content_rows SET ops_json='[]'",
    'DELETE FROM v2_shadow_content_rows',
    "UPDATE v2_shadow_content_rows SET study_id='changed'",
  ]) {
    test('resume rejects corruption: $mutation', () async {
      final job = await create();
      await interruptAfter(job.directory, 1);
      inspect(job.directory, (target) => target.execute(mutation));
      await expectLater(
        resumeLexiconShadowContentV2(job.directory),
        throwsStateError,
      );
    });
  }

  test('source drift rejects initialized job', () async {
    final job = await create();
    db.execute("UPDATE notes SET content='later' ");
    await expectLater(
      resumeLexiconShadowContentV2(job.directory),
      throwsStateError,
    );
    expect(rows(job.directory), isEmpty);
  });

  test('frozen ledger damage rejects before conversion', () async {
    final job = await create();
    final ledger = sqlite3.open(p.join(job.directory, 'identity.sqlite'));
    ledger.execute("UPDATE words SET study_id='changed' WHERE old_word_id=?", [
      ids.first,
    ]);
    ledger.dispose();
    await expectLater(
      resumeLexiconShadowContentV2(job.directory),
      throwsStateError,
    );
    expect(rows(job.directory), isEmpty);
  });

  test(
    'frozen package damage aborts job rather than quarantining words',
    () async {
      final job = await create();
      final manifest =
          jsonDecode(
                await File(p.join(job.directory, 'job.json')).readAsString(),
              )
              as Map;
      final package = (manifest['packages'] as List).single as Map;
      final file = File(
        p.join(
          job.directory,
          'content',
          'versions',
          package['book_id'] as String,
          package['package_id'] as String,
          'content.sqlite',
        ),
      );
      await file.writeAsBytes([0, 1, 2]);
      await expectLater(
        resumeLexiconShadowContentV2(job.directory),
        throwsA(anything),
      );
      expect(rows(job.directory), isEmpty);
    },
  );

  test('another owner cannot enter a live batch or steal it', () async {
    final job = await create();
    final owner = PracticeWriterOwnership.acquire(
      p.join(job.directory, 'application.sqlite'),
    );
    try {
      await expectLater(
        resumeLexiconShadowContentV2(job.directory),
        throwsA(anything),
      );
      expect(rows(job.directory), isEmpty);
    } finally {
      owner.close();
    }
    expect((await resumeLexiconShadowContentV2(job.directory)).processed, 3);
  });

  test(
    'failed initialization preserves directory without publishable manifest',
    () async {
      String? failed;
      await expectLater(
        prepareLexiconShadowContentV2(
          mappingDirectory: mapping.directory,
          outputRoot: output.path,
          beforePublish: (directory) async {
            failed = directory;
            throw StateError('initialization-interrupted');
          },
        ),
        throwsStateError,
      );
      expect(
        await File(p.join(failed!, 'application.sqlite')).exists(),
        isTrue,
      );
      expect(await File(p.join(failed!, 'job.json')).exists(), isFalse);
      await expectLater(
        resumeLexiconShadowContentV2(failed!),
        throwsA(anything),
      );
    },
  );

  test('batch bounds rejected before touching files', () async {
    for (final size in [0, 201]) {
      await expectLater(
        resumeLexiconShadowContentV2('absent', batchSize: size),
        throwsArgumentError,
      );
    }
  });

  test(
    'job manifest changed during staging cannot be marked complete',
    () async {
      final job = await create();
      final file = File(p.join(job.directory, 'job.json'));
      await expectLater(
        stageLexiconShadowContentV2(
          job.directory,
          batchSize: 3,
          onCheckpoint: (_) async {
            await file.writeAsString(' ', mode: FileMode.append);
          },
        ),
        throwsStateError,
      );
      inspect(
        job.directory,
        (target) => expect(
          target
              .select('SELECT phase FROM v2_shadow_content_meta')
              .single
              .values
              .single,
          'staging',
        ),
      );
    },
  );

  test('empty complete application stages with zero identities', () async {
    final empty = await AppDatabaseService.createIsolated(
      p.join(root.path, 'empty.sqlite'),
    );
    try {
      final baseline = await runLexiconShadowPreparationV2(
        sourcePath: empty.dbPath,
        outputRoot: output.path,
      );
      final ledger = await runLexiconShadowMappingV2(
        preparationDirectory: baseline.directory,
        outputRoot: output.path,
      );
      final job = await createLexiconShadowContentV2(
        mappingDirectory: ledger.directory,
        outputRoot: output.path,
      );
      final result = await resumeLexiconShadowContentV2(job.directory);
      expect(result.phase, 'content_staged');
      expect(
        [result.total, result.processed, result.converted, result.quarantined],
        [0, 0, 0, 0],
      );
    } finally {
      empty.dispose();
    }
  });

  test('source changes after last checkpoint prevent completion', () async {
    final job = await create();
    await expectLater(
      stageLexiconShadowContentV2(
        job.directory,
        batchSize: 3,
        onCheckpoint: (_) async {
          db.execute("UPDATE notes SET content='changed-during-staging'");
        },
      ),
      throwsStateError,
    );
    inspect(job.directory, (target) {
      final meta = target.select('SELECT * FROM v2_shadow_content_meta').single;
      expect(meta['phase'], 'staging');
      expect(meta['processed'], 3);
    });
    db.execute("UPDATE notes SET content='private'");
    expect(
      (await resumeLexiconShadowContentV2(job.directory)).phase,
      'content_staged',
    );
  });

  test('unbound ledger stages quarantine without any package', () async {
    mapping = await runLexiconShadowMappingV2(
      preparationDirectory: prepared.directory,
      outputRoot: output.path,
    );
    final job = await create();
    final result = await resumeLexiconShadowContentV2(job.directory);
    expect([result.total, result.converted, result.quarantined], [3, 0, 3]);
    expect(rows(job.directory).first['reason'], 'no_explicit_identity');
  });

  test('unsupported job rules reject without advancing cursor', () async {
    final job = await create();
    final file = File(p.join(job.directory, 'job.json'));
    final manifest = jsonDecode(await file.readAsString()) as Map;
    manifest['rules'] = 'unknown';
    await file.writeAsString(jsonEncode(manifest));
    await expectLater(
      resumeLexiconShadowContentV2(job.directory),
      throwsStateError,
    );
    expect(rows(job.directory), isEmpty);
  });

  test('changed input during initialization never publishes a job', () async {
    String? failed;
    await expectLater(
      prepareLexiconShadowContentV2(
        mappingDirectory: mapping.directory,
        outputRoot: output.path,
        beforePublish: (directory) async {
          failed = directory;
          db.execute("UPDATE notes SET content='changed-before-publish'");
        },
      ),
      throwsStateError,
    );
    expect(await File(p.join(failed!, 'job.json')).exists(), isFalse);
  });
}

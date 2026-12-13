import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_session_ledger_schema.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_writer_ownership.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_delta_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_audit_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import 'support/lexicon_shadow_process_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late String before, after;
  late int word;

  void edit(String path, void Function(Database) action) {
    final db = sqlite3.open(path);
    try {
      action(db);
    } finally {
      db.dispose();
    }
  }

  Map<String, Object?> audit(String path) {
    final db = sqlite3.open(path)..execute('BEGIN');
    try {
      return auditLexiconApplicationStateV2(db);
    } finally {
      db.dispose();
    }
  }

  Future<String> digest(String path) async =>
      sha256.convert(await File(path).readAsBytes()).toString();
  Future<String> create() async => (await createLexiconApplicationDeltaV2(
    beforePath: before,
    afterPath: after,
    outputRoot: root.path,
  )).directory;
  Future<String> replay(
    String delta,
    String source, {
    bool reverse = false,
  }) async => p.join(
    await replayLexiconApplicationDeltaV2(
      deltaDirectory: delta,
      sourcePath: source,
      outputRoot: root.path,
      reverse: reverse,
    ),
    'application.sqlite',
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('delta-');
    before = p.join(root.path, 'before.sqlite');
    after = p.join(root.path, 'after.sqlite');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => root.path,
        );
    AppLogService.instance.resetForTest();
    final app = await AppDatabaseService.createIsolated(before);
    final db = app.isolatedConnection;
    try {
      final book =
          db
                  .select(
                    "SELECT id FROM wordbooks WHERE path='builtin:favorites'",
                  )
                  .single['id']
              as int;
      app.addWord(
        book,
        const WordEntryPayload(
          word: 'independent copy',
          entryUid: 'copy-identity',
          fields: [
            WordFieldItem(
              key: 'meaning',
              label: 'Meaning',
              value: 'personal content',
            ),
          ],
        ),
      );
      word = db.select('SELECT id FROM words').single['id'] as int;
      preparePracticeSessionLedger(db);
      db.execute('CREATE TABLE unknown_values(value, extra)');
      db.execute(
        "INSERT INTO unknown_values(rowid,value,extra) VALUES(17,CAST(x'ff0080' AS TEXT),x'00ff'),(42,9223372036854775807,-0.125),(99,NULL,'same'),(107,NULL,'same')",
      );
      db.execute(
        'CREATE TABLE keyed(a TEXT,b INTEGER,value BLOB,PRIMARY KEY(a,b)) WITHOUT ROWID',
      );
      db.execute("INSERT INTO keyed VALUES('one',1,x'00ff80')");
      db.execute(
        'CREATE TABLE generated(id INTEGER PRIMARY KEY,value INTEGER,twice INTEGER GENERATED ALWAYS AS(value*2) STORED)',
      );
      db.execute('INSERT INTO generated VALUES(1,3)');
      db.execute('CREATE TABLE audit_effects(value TEXT)');
      db.execute(
        "CREATE TRIGGER note_effect AFTER INSERT ON notes BEGIN INSERT INTO audit_effects VALUES('inserted'); END",
      );
      db.execute(
        "INSERT INTO notes(id,title,content) VALUES(50,'before','old')",
      );
      db.execute(
        "INSERT INTO settings(key,value) VALUES('delta_private','keep local credential')",
      );
      db.execute('INSERT INTO progress(word_id,times_correct) VALUES(?,1)', [
        word,
      ]);
    } finally {
      app.dispose();
    }
    edit(before, (db) => db.execute('PRAGMA journal_mode=DELETE'));
    await File(before).copy(after);
    edit(after, (db) {
      db.execute(
        "UPDATE unknown_values SET value=CAST(x'fe00' AS TEXT) WHERE rowid=17",
      );
      db.execute('DELETE FROM unknown_values WHERE rowid=99');
      db.execute(
        "INSERT INTO unknown_values(rowid,value,extra) VALUES(311,x'00fe','new')",
      );
      db.execute(
        "DELETE FROM keyed; INSERT INTO keyed VALUES('two',2,x'fe80')",
      );
      db.execute('UPDATE generated SET value=7');
      db.execute(
        "DELETE FROM notes; INSERT INTO notes(id,title,content) VALUES(77,'after','edited')",
      );
      db.execute(
        "UPDATE settings SET value='edited local credential' WHERE key='delta_private'",
      );
      db.execute('UPDATE progress SET times_correct=4');
      db.execute(
        "INSERT INTO word_memory_events(word_id,event_kind) VALUES(?,'remembered')",
        [word],
      );
      db.execute("INSERT INTO user_marks(word_id,type) VALUES(?,'important')", [
        word,
      ]);
      db.execute("INSERT INTO todos(content) VALUES('new task')");
      db.execute(
        "INSERT INTO timer_records(start_time,duration_minutes) VALUES('2026-11-13',25)",
      );
      db.execute(
        "INSERT INTO practice_sessions VALUES('s','history','[]',0,0,0)",
      );
      db.execute(
        "INSERT INTO practice_session_recovery VALUES('s',2,'{}','{}','completed','t','t')",
      );
      db.execute(
        "INSERT INTO practice_answer_receipts VALUES('s',0,'{\"answer\":true}')",
      );
      db.execute(
        "INSERT INTO practice_task_outbox VALUES('s',0,'{\"entry\":1}')",
      );
    });
  });
  tearDown(() async {
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await root.delete(recursive: true);
  });

  test(
    'all-domain forward and reverse replay preserve exact typed state and source bytes',
    () async {
      final originalHashes = [await digest(before), await digest(after)];
      final left = audit(before), right = audit(after);
      final delta = await create();
      final manifest =
          jsonDecode(await File(p.join(delta, 'delta.json')).readAsString())
              as Map;
      expect(
        manifest['changed_tables'],
        containsAll([
          'unknown_values',
          'keyed',
          'generated',
          'notes',
          'settings',
          'progress',
          'word_memory_events',
          'user_marks',
          'todos',
          'timer_records',
          'practice_sessions',
          'practice_session_recovery',
          'practice_answer_receipts',
          'practice_task_outbox',
          'sqlite_sequence',
        ]),
      );
      expect(manifest['changed_tables'], isNot(contains('words')));
      final forward = await replay(delta, before);
      expect(audit(forward), right);
      final reverse = await replay(delta, forward, reverse: true);
      expect(audit(reverse), left);
      expect(audit(await replay(delta, reverse)), right);
      expect([await digest(before), await digest(after)], originalHashes);
      edit(forward, (db) {
        expect(
          db
              .select(
                'SELECT hex(value) AS v FROM unknown_values WHERE rowid=17',
              )
              .single['v'],
          'FE00',
        );
        expect(db.select('SELECT twice FROM generated').single['twice'], 14);
        expect(
          db.select('SELECT count(*) AS n FROM audit_effects').single['n'],
          2,
        );
        db.execute("INSERT INTO notes(title) VALUES('next')");
        expect(db.lastInsertRowId, 78);
        expect(
          db.select('SELECT count(*) AS n FROM audit_effects').single['n'],
          3,
        );
      });
    },
  );

  test('increment is portable without original endpoint paths', () async {
    final delta = await create();
    final expected = audit(after);
    await File(after).rename('$after.offline');
    final baseline = await File(before).rename('$before.offline');
    expect(audit(await replay(delta, baseline.path)), expected);
  });

  test(
    'unchanged sparse sequence rowids survive writes to other tables',
    () async {
      edit(
        before,
        (db) => db.execute('UPDATE sqlite_sequence SET rowid=rowid+1000'),
      );
      await File(before).copy(after);
      edit(after, (db) => db.execute("UPDATE notes SET title='no new ID'"));
      final delta = await create();
      expect(audit(await replay(delta, before)), audit(after));
    },
  );

  test(
    'terminal typed audit rejects substituted values even with a refreshed payload checksum',
    () async {
      final delta = await create();
      final payloadFile = p.join(delta, 'delta.sqlite');
      edit(payloadFile, (db) {
        final row = db
            .select(
              "SELECT payload FROM images WHERE side=1 AND table_name='unknown_values' AND ordinal=1",
            )
            .single;
        final payload = jsonDecode(row['payload'] as String) as List;
        payload[1] = [
          'text',
          base64Encode([1, 2, 3]),
        ];
        db.execute(
          "UPDATE images SET payload=? WHERE side=1 AND table_name='unknown_values' AND ordinal=1",
          [jsonEncode(payload)],
        );
      });
      final file = File(p.join(delta, 'delta.json'));
      final manifest = jsonDecode(await file.readAsString()) as Map;
      manifest['payload'] = {
        'bytes': await File(payloadFile).length(),
        'sha256': await digest(payloadFile),
      };
      await file.writeAsString(jsonEncode(manifest));
      await expectLater(replay(delta, before), throwsStateError);
      final failed = root.listSync().whereType<Directory>().singleWhere(
        (d) => p.basename(d.path).startsWith('.dr-'),
      );
      expect(audit(p.join(failed.path, 'application.sqlite')), audit(before));
    },
  );

  test('no-op preserves identity without recording unchanged tables', () async {
    final identical = p.join(root.path, 'identical.sqlite');
    await File(before).copy(identical);
    final delta = await createLexiconApplicationDeltaV2(
      beforePath: before,
      afterPath: identical,
      outputRoot: root.path,
    );
    expect(delta.changedTables, 0);
    expect(audit(await replay(delta.directory, before)), audit(before));
  });

  test('already applied and unrelated source changes are conflicts', () async {
    final delta = await create();
    final applied = await replay(delta, before);
    await expectLater(replay(delta, applied), throwsStateError);
    edit(before, (db) => db.execute("UPDATE notes SET title='concurrent'"));
    await expectLater(replay(delta, before), throwsStateError);
  });

  test('changed schema and unmarked application are rejected', () async {
    edit(after, (db) => db.execute('CREATE TABLE later_schema(value)'));
    await expectLater(create(), throwsStateError);
    edit(
      after,
      (db) => db.execute(
        'DROP TABLE later_schema; DELETE FROM lexicon_isolation_meta',
      ),
    );
    await expectLater(create(), throwsStateError);
  });

  test('corrupt payload and incomplete table inventory are rejected', () async {
    final delta = await create();
    edit(
      p.join(delta, 'delta.sqlite'),
      (db) => db.execute('DELETE FROM images WHERE ordinal=1'),
    );
    await expectLater(replay(delta, before), throwsStateError);
    final fresh = await create();
    final file = File(p.join(fresh, 'delta.json'));
    final manifest = jsonDecode(await file.readAsString()) as Map;
    manifest['changed_tables'] = [];
    await file.writeAsString(jsonEncode(manifest));
    await expectLater(replay(fresh, before), throwsStateError);
  });

  test(
    'mid-replay failure rolls back all rows and triggers without publishing',
    () async {
      final delta = await create();
      await expectLater(
        replayLexiconApplicationDeltaInWorkerV2(
          deltaDirectory: delta,
          sourcePath: before,
          outputRoot: root.path,
          onTable: (_) => throw StateError('injected'),
        ),
        throwsStateError,
      );
      expect(
        root.listSync().where((f) => p.basename(f.path).startsWith('dr-')),
        isEmpty,
      );
      final staged = root.listSync().whereType<Directory>().singleWhere(
        (d) => p.basename(d.path).startsWith('.dr-'),
      );
      expect(audit(p.join(staged.path, 'application.sqlite')), audit(before));
      expect(audit(await replay(delta, before)), audit(after));
    },
  );

  test(
    'ownership and journal guards reject live or unsealed endpoints',
    () async {
      final owner = PracticeWriterOwnership.acquire(after);
      try {
        await expectLater(create(), throwsA(isA<SqliteException>()));
      } finally {
        owner.close();
      }
      await File('$after-journal').writeAsString('unsealed');
      await expectLater(create(), throwsStateError);
    },
  );

  test(
    'unsupported virtual table does not silently lose shadow state',
    () async {
      edit(
        before,
        (db) => db.execute('CREATE VIRTUAL TABLE extra_fts USING fts5(value)'),
      );
      edit(
        after,
        (db) => db.execute('CREATE VIRTUAL TABLE extra_fts USING fts5(value)'),
      );
      await expectLater(create(), throwsStateError);
    },
  );

  test(
    'real canonical edit and reference collection replay hydrate under the original study identity',
    () async {
      final fixtureRoot = await Directory(p.join(root.path, 'v2')).create();
      final fixture = await createShadowProcessFixture(fixtureRoot.path);
      final job = fixture['job'] as String;
      await resumeLexiconShadowAdoptionV2(job);
      final live = p.join(job, 'application.sqlite');
      final contentRoot = p.join(job, 'content');
      final book = fixture['book'] as int;
      var app = await AppDatabaseService.openIsolated(live);
      var catalog = await LexiconApplicationCatalogV2.open(app, contentRoot);
      final original = app.getWordsLite(book).first;
      await catalog.close();
      app.dispose();
      edit(live, (db) => db.execute('PRAGMA journal_mode=DELETE'));
      await File(live).copy(before);
      app = await AppDatabaseService.openIsolated(live);
      catalog = await LexiconApplicationCatalogV2.open(app, contentRoot);
      late int favorites;
      try {
        final summary = app.getWordsLite(book).first;
        final draft = await catalog.loadEditDraft(summary);
        await catalog.saveOverlay(
          summary: summary,
          expectedContentRevision: draft.upstream.revision,
          expectedOverlayVersion: draft.overlayVersion,
          operations: [
            ...draft.operations,
            LexiconOverlayOp.set(['lemma'], 'after-delta-edit'),
          ],
          eventId: 'delta-real-edit',
        );
        final edited = app
            .getWordsLite(book)
            .singleWhere((w) => w.id == summary.id);
        favorites =
            app.isolatedConnection
                    .select(
                      "SELECT id FROM wordbooks WHERE path='builtin:favorites'",
                    )
                    .single['id']
                as int;
        app.upsertWord(favorites, edited.toPayload());
        app.isolatedConnection.execute(
          'INSERT INTO progress(word_id,times_correct) VALUES(?,9)',
          [summary.id],
        );
        app.isolatedConnection.execute(
          "INSERT INTO notes(title,content) VALUES('after switch','retained')",
        );
      } finally {
        await catalog.close();
        app.dispose();
      }
      edit(live, (db) => db.execute('PRAGMA journal_mode=DELETE'));
      await File(live).copy(after);
      final delta = await create();
      final forward = await replay(delta, before);
      final backward = await replay(delta, forward, reverse: true);
      expect(audit(forward), audit(after));
      expect(audit(backward), audit(before));
      for (final pair in [(forward, true), (backward, false)]) {
        final restoredApp = await AppDatabaseService.openIsolated(pair.$1);
        final restoredCatalog = await LexiconApplicationCatalogV2.open(
          restoredApp,
          contentRoot,
        );
        try {
          final summary = restoredApp
              .getWordsLite(book)
              .singleWhere((w) => w.id == original.id);
          final full = await restoredCatalog.hydrate(
            summary,
            fieldLabel: (key) => key,
          );
          expect(full!.word, pair.$2 ? 'after-delta-edit' : original.word);
          expect(full.entryUid, original.entryUid);
          expect(
            restoredApp.getWordsLite(favorites).map((w) => w.id),
            pair.$2 ? [original.id] : isEmpty,
          );
          final progress = restoredApp.isolatedConnection.select(
            'SELECT times_correct FROM progress WHERE word_id=?',
            [original.id],
          );
          expect(
            progress.map((r) => r['times_correct']),
            pair.$2 ? [9] : isEmpty,
          );
        } finally {
          await restoredCatalog.close();
          restoredApp.dispose();
        }
      }
    },
  );
}

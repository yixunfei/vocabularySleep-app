import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_shadow_preparation_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_session_ledger_schema.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_writer_ownership.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_audit_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, output;
  late AppDatabaseService app;
  late Database db;
  late int word;
  var defaultPathRequests = 0;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUp(() async {
    root = await Directory.systemTemp.createTemp('shadow-prepare-');
    output = await Directory(p.join(root.path, 'jobs')).create();
    defaultPathRequests = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          defaultPathRequests++;
          return root.path;
        });
    AppLogService.instance.resetForTest();
    app = await AppDatabaseService.createIsolated(
      p.join(root.path, 'legacy.sqlite'),
    );
    db = app.isolatedConnection;
    final book = app.createWordbook('Legacy');
    app.addWord(
      book,
      const WordEntryPayload(
        word: 'alpha',
        rawContent: '  raw  ',
        fields: [
          WordFieldItem(
            key: 'meaning',
            label: 'Meaning',
            value: 'first',
            style: WordFieldStyle(accentHex: '#112233'),
            tags: ['x'],
            media: [
              WordFieldMediaItem(
                type: WordFieldMediaType.audio,
                source: 'file:old.mp3',
              ),
            ],
          ),
        ],
      ),
    );
    word = app.getWordsLite(book).single.id!;
    app.upsertWordMemoryProgress(
      WordMemoryProgress(
        wordId: word,
        timesCorrect: 7,
        easeFactor: 2.1,
        intervalDays: 4,
      ),
    );
    db.execute("INSERT INTO settings VALUES('playConfig',?)", [
      jsonEncode({
        'tts': {'apiKey': 'synthetic-local-secret'},
        'custom': [null, false, 0],
      }),
    ]);
    db.execute("INSERT INTO notes(title,content) VALUES('note','body')");
    db.execute("INSERT INTO todos(content,priority) VALUES('todo',3)");
    db.execute(
      "INSERT INTO timer_records(start_time,duration_minutes) VALUES('2026-11-13',25)",
    );
    db.execute(
      "INSERT INTO user_marks(word_id,type,note) VALUES(?,'important','mark')",
      [word],
    );
    db.execute('CREATE TABLE custom_values(label TEXT,value)');
    db.execute(
      'CREATE TABLE custom_keyed(k TEXT PRIMARY KEY,v BLOB) WITHOUT ROWID',
    );
    db.execute(
      'CREATE VIEW custom_view AS SELECT label,value FROM custom_values',
    );
    for (final value in [
      null,
      '',
      1,
      1.0,
      '1',
      9007199254740993,
      Uint8List.fromList([0, 255, 8]),
    ]) {
      db.execute('INSERT INTO custom_values(label,value) VALUES(?,?)', [
        'same',
        value,
      ]);
    }
    db.execute(
      "INSERT INTO custom_values(rowid,label,value) VALUES(99,'same','')",
    );
    db.execute('INSERT INTO custom_keyed VALUES(?,?)', [
      'key',
      Uint8List.fromList([0, 1, 255]),
    ]);
    preparePracticeSessionLedger(db);
    db.execute(
      "INSERT INTO practice_sessions VALUES('session','saved','[]',1,0,0)",
    );
    db.execute("INSERT INTO practice_session_queue VALUES('session',0,?)", [
      word,
    ]);
    db.execute(
      "INSERT INTO practice_answer_receipts VALUES('session',0,'{\"saved\":true}')",
    );
    db.execute(
      "INSERT INTO practice_task_outbox VALUES('session',0,'{\"pending\":true}')",
    );
  });
  tearDown(() async {
    app.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });
  Future<LexiconShadowPreparationV2> prepare() => runLexiconShadowPreparationV2(
    sourcePath: app.dbPath,
    outputRoot: output.path,
  );
  Map<String, Object?> audit(Database connection) {
    connection.execute('BEGIN');
    try {
      return auditLexiconShadowInputV2(connection);
    } finally {
      connection.execute('ROLLBACK');
    }
  }

  Future<Map> manifest(String dir) async =>
      jsonDecode(await File(p.join(dir, 'preparation.json')).readAsString())
          as Map;

  test(
    'online full copy preserves WAL, all domains, types, rowids and settings without source writes',
    () async {
      final original = audit(db);
      final sourceBytes = await File(app.dbPath).readAsBytes();
      final wal = File('${app.dbPath}-wal');
      final walBefore = await wal.readAsBytes();
      final result = await prepare();
      expect(result.wordCount, 1);
      expect(result.tableCount, greaterThan(20));
      expect(defaultPathRequests, 0);
      expect(await File(app.dbPath).readAsBytes(), sourceBytes);
      expect(await wal.readAsBytes(), walBefore);
      final m = await manifest(result.directory);
      expect(m['phase'], 'prepared');
      expect(m['switch_allowed'], false);
      expect(jsonEncode(m), isNot(contains('synthetic-local-secret')));
      expect(m['input'], original);
      for (final name in ['baseline.sqlite', 'shadow.sqlite']) {
        final path = p.join(result.directory, name);
        final copy = sqlite3.open(path, mode: OpenMode.readOnly);
        try {
          expect(audit(copy), original);
          expect(
            copy
                .select('SELECT rowid FROM custom_values ORDER BY rowid')
                .last
                .values
                .single,
            99,
          );
          expect(
            copy
                .select("SELECT value FROM settings WHERE key='playConfig'")
                .single['value'],
            contains('synthetic-local-secret'),
          );
          expect(
            copy
                .select('SELECT times_correct FROM progress')
                .single['times_correct'],
            7,
          );
          expect(
            copy.select('SELECT * FROM practice_task_outbox'),
            hasLength(1),
          );
        } finally {
          copy.dispose();
        }
        final bytes = await File(path).readAsBytes();
        expect(m['files'][name]['sha256'], sha256.convert(bytes).toString());
      }
      expect(
        (await reopenLexiconShadowPreparationV2(
          result.directory,
        )).sourceFingerprint,
        result.sourceFingerprint,
      );
      expect(output.listSync(), hasLength(1));
    },
  );

  test(
    'same-count source edit invalidates a prepared baseline without deleting it',
    () async {
      final result = await prepare();
      db.execute("UPDATE notes SET content='changed'");
      await expectLater(
        reopenLexiconShadowPreparationV2(result.directory),
        throwsStateError,
      );
      expect(
        File(p.join(result.directory, 'baseline.sqlite')).existsSync(),
        true,
      );
      expect(
        db.select('SELECT content FROM notes').single['content'],
        'changed',
      );
    },
  );

  test(
    'changes during preparation cannot be published as a current input',
    () async {
      await expectLater(
        prepareLexiconShadowV2(
          sourcePath: app.dbPath,
          outputRoot: output.path,
          onStage: (stage) async {
            if (stage == 'baseline_ready') {
              db.execute("UPDATE notes SET content='during'");
            }
          },
        ),
        throwsStateError,
      );
      final attempts = output.listSync().whereType<Directory>().toList();
      expect(attempts, hasLength(1));
      expect(p.basename(attempts.single.path), startsWith('.shadow-'));
      expect(
        File(p.join(attempts.single.path, 'baseline.sqlite')).existsSync(),
        true,
      );
      expect(
        File(p.join(attempts.single.path, 'preparation.json')).existsSync(),
        false,
      );
      final retry = await prepare();
      expect(retry.sourceFingerprint, audit(db)['fingerprint']);
      expect(output.listSync(), hasLength(2));
    },
  );

  for (final target in ['baseline.sqlite', 'shadow.sqlite']) {
    test(
      '$target content tampering is rejected with unchanged row counts',
      () async {
        final result = await prepare();
        final copy = sqlite3.open(p.join(result.directory, target));
        copy.execute("UPDATE notes SET content='tamper'");
        copy.dispose();
        await expectLater(
          reopenLexiconShadowPreparationV2(result.directory),
          throwsStateError,
        );
        expect(
          db.select('SELECT content FROM notes').single['content'],
          'body',
        );
      },
    );
  }

  test(
    'manifest count or rules changes cannot reuse its old fingerprint',
    () async {
      final result = await prepare();
      final path = File(p.join(result.directory, 'preparation.json'));
      final m = await manifest(result.directory);
      m['input']['tables']['words']['rows'] = 2;
      await path.writeAsString(jsonEncode(m));
      await expectLater(
        reopenLexiconShadowPreparationV2(result.directory),
        throwsStateError,
      );
      m['input']['tables']['words']['rows'] = 1;
      m['rules'] = 'future';
      await path.writeAsString(jsonEncode(m));
      await expectLater(
        reopenLexiconShadowPreparationV2(result.directory),
        throwsStateError,
      );
    },
  );

  test(
    'live ownership and unreleased leases block preparation without stealing ownership',
    () async {
      final owner = PracticeWriterOwnership.acquire(app.dbPath);
      try {
        await expectLater(prepare(), throwsA(isA<SqliteException>()));
      } finally {
        owner.close();
      }
      db.execute(
        "INSERT INTO practice_writer_lease(id,owner) VALUES(1,'unknown-owner')",
      );
      await expectLater(prepare(), throwsStateError);
      expect(
        db.select('SELECT owner FROM practice_writer_lease').single['owner'],
        'unknown-owner',
      );
    },
  );

  test(
    'prepare owns the practice mutex until success or failure completes',
    () async {
      await expectLater(
        prepareLexiconShadowV2(
          sourcePath: app.dbPath,
          outputRoot: output.path,
          onStage: (stage) async {
            if (stage == 'baseline_ready') {
              expect(
                () => PracticeWriterOwnership.acquire(app.dbPath),
                throwsA(isA<SqliteException>()),
              );
              throw StateError('injected interruption');
            }
          },
        ),
        throwsStateError,
      );
      final owner = PracticeWriterOwnership.acquire(app.dbPath);
      owner.close();
      expect(
        File(
          p.join(output.listSync().single.path, 'baseline.sqlite'),
        ).existsSync(),
        true,
      );
      expect((await prepare()).wordCount, 1);
    },
  );

  test(
    'unmarked or unsupported input is refused without creating a job',
    () async {
      db.execute('PRAGMA user_version=99');
      await expectLater(prepare(), throwsStateError);
      expect(output.listSync(), isEmpty);
      db.execute('PRAGMA user_version=10');
      db.execute('DROP TABLE lexicon_isolation_meta');
      await expectLater(prepare(), throwsStateError);
      expect(output.listSync(), isEmpty);
    },
  );

  test(
    'orphaned foreign relationships and already canonical sources are rejected',
    () async {
      db.execute('PRAGMA foreign_keys=OFF');
      db.execute('UPDATE user_marks SET word_id=999999');
      db.execute('PRAGMA foreign_keys=ON');
      await expectLater(prepare(), throwsStateError);
      db.execute('UPDATE user_marks SET word_id=?', [word]);
      final catalog = await LexiconApplicationCatalogV2.open(
        app,
        p.join(root.path, 'content'),
      );
      try {
        await expectLater(prepare(), throwsStateError);
      } finally {
        await catalog.close();
      }
    },
  );

  test('unknown practice ledger version blocks preparation', () async {
    db.execute('UPDATE practice_ledger_version SET version=999');
    await expectLater(prepare(), throwsStateError);
    expect(
      db
          .select('SELECT version FROM practice_ledger_version')
          .single['version'],
      999,
    );
  });

  test(
    'final publication rechecks copies and rejects late tampering',
    () async {
      await expectLater(
        prepareLexiconShadowV2(
          sourcePath: app.dbPath,
          outputRoot: output.path,
          onStage: (stage) async {
            if (stage == 'before_publish') {
              final directory = output
                  .listSync()
                  .whereType<Directory>()
                  .single
                  .path;
              final copy = sqlite3.open(p.join(directory, 'shadow.sqlite'));
              copy.execute("UPDATE notes SET content='late'");
              copy.dispose();
            }
          },
        ),
        throwsStateError,
      );
      expect(
        output.listSync().whereType<Directory>().every(
          (d) => p.basename(d.path).startsWith('.shadow-'),
        ),
        true,
      );
    },
  );

  test('unexpected sidecars prevent reopening a prepared copy', () async {
    final result = await prepare();
    await File(
      p.join(result.directory, 'shadow.sqlite-wal'),
    ).writeAsString('unexpected');
    await expectLater(
      reopenLexiconShadowPreparationV2(result.directory),
      throwsStateError,
    );
  });

  test(
    'malformed historical TEXT bytes are preserved and distinguishable',
    () async {
      db.execute(
        "INSERT INTO custom_values(label,value) VALUES('raw',CAST(x'80' AS TEXT))",
      );
      final result = await prepare();
      final baseline = sqlite3.open(
        p.join(result.directory, 'baseline.sqlite'),
        mode: OpenMode.readOnly,
      );
      try {
        expect(
          baseline
              .select(
                "SELECT hex(value) AS value FROM custom_values WHERE label='raw'",
              )
              .single['value'],
          '80',
        );
      } finally {
        baseline.dispose();
      }
      db.execute(
        "UPDATE custom_values SET value=CAST(x'81' AS TEXT) WHERE label='raw'",
      );
      await expectLater(
        reopenLexiconShadowPreparationV2(result.directory),
        throwsStateError,
      );
    },
  );

  test(
    'audit requires a snapshot and differentiates equal-looking SQLite storage classes',
    () {
      expect(() => auditLexiconShadowInputV2(db), throwsStateError);
      final before = audit(db);
      db.execute(
        "UPDATE custom_values SET value='1' WHERE typeof(value)='integer' AND value=1",
      );
      final after = audit(db);
      expect(after['fingerprint'], isNot(before['fingerprint']));
      expect(
        (after['tables'] as Map)['custom_values']['rows'],
        (before['tables'] as Map)['custom_values']['rows'],
      );
    },
  );
}

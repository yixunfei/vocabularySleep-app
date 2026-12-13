import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_writer.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_wal_history_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_rollback_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import 'support/lexicon_shadow_process_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, archives, replays;
  late String path;
  LexiconApplicationWalCaptureV2? capture;

  Future<LexiconApplicationWalCaptureV2> begin() =>
      LexiconApplicationWalCaptureV2.begin(
        rehearsalRoot: root.path,
        databasePath: path,
        outputRoot: archives.path,
      );

  Future<String> replay(LexiconApplicationWalArchiveV2 archive, int commits) =>
      replayLexiconApplicationWalV2(
        rehearsalRoot: root.path,
        archiveDirectory: archive.directory,
        commits: commits,
        outputRoot: replays.path,
      ).then((directory) => p.join(directory, 'application.sqlite'));

  setUp(() async {
    root = await Directory.systemTemp.createTemp('law-');
    await File(p.join(root.path, '.practice-process-test')).create();
    archives = await Directory(p.join(root.path, 'a')).create();
    replays = await Directory(p.join(root.path, 'r')).create();
    path = p.join(root.path, 'application.sqlite');
    final app = await AppDatabaseService.createIsolated(path);
    try {
      app.isolatedConnection.execute('''
        CREATE TABLE unknown_rows(id INTEGER PRIMARY KEY AUTOINCREMENT, value);
        INSERT INTO unknown_rows(id,value) VALUES(42,CAST(x'ff0080' AS TEXT));
      ''');
    } finally {
      app.dispose();
    }
    _sql(path, (db) => db.execute('PRAGMA journal_mode=DELETE'));
  });

  tearDown(() async {
    capture?.close();
    capture = null;
    await root.delete(recursive: true);
  });

  test(
    'retains each committed state across writers and cancellations',
    () async {
      final controller = capture = await begin();
      final empty = await controller.capture();
      expect(empty.commits, 0);
      expect(empty.terminalFingerprint, empty.baselineFingerprint);
      expect(_value(await replay(empty, 0)), 'FF0080');
      _sql(path, (db) {
        db.execute('PRAGMA wal_autocheckpoint=1');
        db.execute("UPDATE unknown_rows SET value=x'00ff' WHERE id=42");
        db.execute('''
        BEGIN;
        UPDATE unknown_rows SET value=x'01' WHERE id=42;
        SAVEPOINT discarded;
        UPDATE unknown_rows SET value=x'02' WHERE id=42;
        ROLLBACK TO discarded;
        ROLLBACK;
      ''');
      });
      final first = await controller.capture();
      expect(first.commits, 1);
      _sql(path, (db) {
        db.execute('PRAGMA wal_autocheckpoint=1');
        db.execute('''
        BEGIN;
        UPDATE unknown_rows SET value=CAST(x'ff0080' AS TEXT) WHERE id=42;
        COMMIT;
        BEGIN;
        CREATE TABLE projection(value REAL, doubled REAL GENERATED ALWAYS AS (value*2) STORED);
        INSERT INTO projection(value) VALUES(-0.125);
        INSERT INTO unknown_rows(value) VALUES(x'dead');
        DELETE FROM unknown_rows WHERE id=43;
        COMMIT;
      ''');
      });
      final last = await controller.capture();
      expect(last.commits, 3);
      final finalState = await replay(last, 3);
      final secondState = await replay(last, 2);
      final firstState = await replay(last, 1);
      expect(_value(firstState), '00FF');
      expect(_value(secondState), 'FF0080');
      expect(_value(finalState), 'FF0080');
      _sql(finalState, (db) {
        expect(
          db.select('SELECT doubled FROM projection').single['doubled'],
          -0.25,
        );
        final value = db
            .select('SELECT typeof(value) FROM unknown_rows')
            .single;
        expect(value.values.single, 'text');
        expect(
          db
              .select(
                "SELECT seq FROM sqlite_sequence WHERE name='unknown_rows'",
              )
              .single['seq'],
          43,
        );
      });
      _sql(firstState, (db) {
        expect(
          db.select("SELECT 1 FROM sqlite_master WHERE name='projection'"),
          isEmpty,
        );
        expect(
          db
              .select('SELECT typeof(value) FROM unknown_rows')
              .single
              .values
              .single,
          'blob',
        );
      });
    },
  );

  test('publication failure leaves a prior archive and can retry', () async {
    final controller = capture = await begin();
    _sql(path, (db) => db.execute("UPDATE unknown_rows SET value=x'01'"));
    final first = await controller.capture();
    _sql(path, (db) => db.execute("UPDATE unknown_rows SET value=x'02'"));
    await expectLater(
      controller.capture(
        beforePublish: () async => throw StateError('interrupted'),
      ),
      throwsStateError,
    );
    final epoch = Directory(p.dirname(first.directory));
    final published = await epoch
        .list()
        .where((entry) => p.basename(entry.path).startsWith('w-'))
        .toList();
    expect(published.map((entry) => entry.path), [first.directory]);
    expect(_value(await replay(first, 1)), '01');
    final next = await controller.capture();
    expect(next.commits, 2);
    // The source and the supervising process are unnecessary for replay.
    controller.close();
    await File(path).rename(p.join(root.path, 'offline.sqlite'));
    expect(_value(await replay(next, 2)), '02');
    expect(_value(await replay(next, 1)), '01');
  });

  test('an open write transaction cannot be mistaken for a commit', () async {
    final controller = capture = await begin();
    final writer = sqlite3.open(path, mode: OpenMode.readWrite);
    try {
      writer.execute('PRAGMA cache_size=4; BEGIN IMMEDIATE');
      writer.execute('''
        WITH RECURSIVE rows(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM rows WHERE n<80)
        INSERT INTO unknown_rows(value) SELECT randomblob(4096) FROM rows;
      ''');
      await expectLater(controller.capture(), throwsA(isA<SqliteException>()));
      writer.execute('ROLLBACK');
    } finally {
      writer.dispose();
    }
    expect((await controller.capture()).commits, 0);
    _sql(path, (db) => db.execute("UPDATE unknown_rows SET value=x'33'"));
    final archive = await controller.capture();
    expect(archive.commits, 1);
    expect(_value(await replay(archive, 1)), '33');
  });

  test('rejects truncation even with a refreshed archive SHA', () async {
    final controller = capture = await begin();
    _sql(path, (db) => db.execute("UPDATE unknown_rows SET value=x'01'"));
    final archive = await controller.capture();
    await expectLater(replay(archive, 2), throwsStateError);
    final wal = File(p.join(archive.directory, 'committed.wal'));
    final intact = await wal.readAsBytes();
    final truncated = intact.sublist(0, intact.length - 1);
    await wal.writeAsBytes(truncated);
    await expectLater(replay(archive, 1), throwsStateError);
    final manifest = File(p.join(archive.directory, 'history.json'));
    final value = jsonDecode(await manifest.readAsString()) as Map;
    value['wal'] = {
      'bytes': truncated.length,
      'sha256': sha256.convert(truncated).toString(),
    };
    await manifest.writeAsString(jsonEncode(value));
    await expectLater(replay(archive, 1), throwsStateError);
    expect(await replays.list().isEmpty, isTrue);
  });

  test(
    'reconstructed canonical writes survive reversal into the legacy model',
    () async {
      final sandbox = await Directory(p.join(root.path, 'cv2')).create();
      final fixture = await createShadowProcessFixture(sandbox.path);
      final job = fixture['job'] as String;
      final database = p.join(job, 'application.sqlite');
      final content = p.join(job, 'content');
      final book = fixture['book'] as int;
      final ids = (fixture['ids'] as List).cast<int>();
      await resumeLexiconShadowAdoptionV2(job);
      final controller = capture = await LexiconApplicationWalCaptureV2.begin(
        rehearsalRoot: root.path,
        databasePath: database,
        outputRoot: archives.path,
      );
      final view = const PracticeSessionPreferences().toJsonMap();
      late String receipt;
      late int answeredAt;
      final app = await AppDatabaseService.openIsolated(database);
      try {
        final catalog = await LexiconApplicationCatalogV2.open(app, content);
        try {
          final pin = await catalog.capturePracticeContent(
            wordbookId: book,
            orderedIds: ids,
          );
          final entries = await catalog.readPracticeContent(
            pin.id,
            fieldLabel: (key) => key,
          );
          final writer = await PracticeSessionWriter.open(
            path: database,
            backupPath: fixture['source'] as String,
          );
          try {
            await writer.launchPinnedPractice(
              PracticeRecoveryContext.pinned(
                sessionId: 'wal-practice',
                title: 'WAL practice',
                contentSnapshot: pin,
              ),
              view,
            );
            final answer = PracticeSessionSubmission(
              question: const PracticeQuestionIdentity(
                sessionId: 'wal-practice',
                index: 0,
              ),
              entry: entries.first.word,
              remembered: true,
              createdAt: DateTime.utc(2026, 11, 20, 1),
              recoveryView: view,
              contentSnapshotId: pin.id,
            );
            await writer.submit(answer);
            receipt = answer.payload;
            answeredAt = (await controller.capture()).commits;
          } finally {
            await writer.close();
          }
          final summary = app.getWordsLiteByIds(book, [ids.last]).single;
          final draft = await catalog.loadEditDraft(summary);
          await catalog.saveOverlay(
            summary: summary,
            expectedContentRevision: draft.upstream.revision,
            expectedOverlayVersion: draft.overlayVersion,
            operations: [
              LexiconOverlayOp.set(['lemma'], 'edited-after-answer'),
            ],
            eventId: 'wal-history-edit',
          );
        } finally {
          await catalog.close();
        }
      } finally {
        app.dispose();
      }
      final archive = await controller.capture();
      expect(archive.commits, greaterThan(answeredAt));
      final afterAnswer = await replay(archive, answeredAt);
      final afterEdit = await replay(archive, archive.commits);
      _sql(afterAnswer, (db) => _verifyAnswer(db, receipt, leases: 1));
      _sql(afterEdit, (db) => _verifyAnswer(db, receipt, leases: 0));
      final replayed = await AppDatabaseService.openIsolated(afterEdit);
      try {
        final catalog = await LexiconApplicationCatalogV2.open(
          replayed,
          content,
        );
        try {
          final summary = replayed.getWordsLiteByIds(book, [ids.last]).single;
          final word = await catalog.hydrate(summary, fieldLabel: (key) => key);
          expect(word?.id, ids.last);
          expect(word?.word, 'edited-after-answer');
        } finally {
          await catalog.close();
        }
      } finally {
        replayed.dispose();
      }
      final legacy = fixture['source'] as String;
      for (final checkpoint in [legacy, afterEdit]) {
        _sql(checkpoint, (db) => db.execute('PRAGMA journal_mode=DELETE'));
      }
      final rollback = await createLexiconLegacyRollbackV2(
        legacyCheckpointPath: legacy,
        currentCheckpointPath: afterEdit,
        outputRoot: replays.path,
        fieldLabel: (key) => key,
      );
      await verifyLexiconLegacyRollbackV2(rollback.directory);
      _sql(p.join(rollback.directory, 'application.sqlite'), (db) {
        _verifyAnswer(db, receipt, leases: 0);
        final row = db.select('SELECT word FROM words WHERE id=?', [ids.last]);
        expect(row.single['word'], 'edited-after-answer');
      });
    },
  );

  final dart = Platform.environment['LEXICON_WAL_TEST_DART'];
  test(
    'committed prefix survives forced writer termination and a new process',
    () async {
      final controller = capture = await begin();
      List<String> args(String phase) => [
        '--disable-dart-dev',
        '--packages=.dart_tool/package_config.json',
        'test/support/lexicon_wal_process_writer.dart',
        root.path,
        phase,
      ];
      final process = await Process.start(dart!, args('interrupt'));
      final errors = process.stderr.transform(utf8.decoder).join();
      int interrupted;
      try {
        final ready = await process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first
            .timeout(const Duration(seconds: 20));
        expect(ready, 'uncommitted:${process.pid}');
        expect(await File('$path-wal').length(), greaterThan(128 * 1024));
        expect(process.kill(ProcessSignal.sigkill), isTrue);
      } finally {
        process.kill(ProcessSignal.sigkill);
        interrupted = await process.exitCode.timeout(
          const Duration(seconds: 10),
        );
      }
      expect(interrupted, isNot(0), reason: await errors);
      final first = await controller.capture();
      expect(first.commits, 1);
      expect(_value(await replay(first, 1)), '44');
      final restarted = await Process.run(dart, args('resume'));
      expect(restarted.exitCode, 0, reason: restarted.stderr as String);
      expect((restarted.stdout as String).trim(), matches(r'^committed:\d+$'));
      expect(
        (restarted.stdout as String).trim(),
        isNot('committed:${process.pid}'),
      );
      final archive = await controller.capture();
      expect(archive.commits, 2);
      expect(_value(await replay(archive, 2)), '55');
      expect(_value(await replay(archive, 1)), '44');
      _sql(await replay(archive, 2), (db) {
        expect(
          db.select('SELECT count(*) FROM unknown_rows').single.values.single,
          1,
        );
      });
      stdout.writeln(
        'WAL writer ${process.pid} exited $interrupted uncleanly, '
        'then ${(restarted.stdout as String).trim()} with '
        '${archive.commits} replayable commits',
      );
    },
    skip: dart == null
        ? 'Set LEXICON_WAL_TEST_DART to the SDK executable'
        : false,
  );
}

void _verifyAnswer(Database db, String receipt, {required int leases}) {
  expect(
    db.select('SELECT payload FROM practice_answer_receipts').single['payload'],
    receipt,
  );
  expect(
    db.select('SELECT count(*) FROM word_memory_events').single.values.single,
    1,
  );
  expect(
    db
        .select('SELECT count(*) FROM practice_writer_lease')
        .single
        .values
        .single,
    leases,
  );
}

String _value(String path) => _sql(
  path,
  (db) =>
      db
              .select('SELECT hex(value) FROM unknown_rows WHERE id=42')
              .single
              .values
              .single
          as String,
);

T _sql<T>(String path, T Function(Database) action) {
  final db = sqlite3.open(path, mode: OpenMode.readWrite);
  try {
    return action(db);
  } finally {
    db.dispose();
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_writer_ownership.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_wal_history_v2.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, replays, store;
  late String source;
  LexiconApplicationWalTimelineV2? timeline;

  Future<LexiconApplicationWalTimelineV2> open({
    String? database,
    LexiconApplicationWalBudgetV2? budget,
  }) => LexiconApplicationWalTimelineV2.open(
    rehearsalRoot: root.path,
    databasePath: database ?? source,
    timelineDirectory: store.path,
    budget: budget,
  );

  Future<String> replay(int commit) => replayLexiconApplicationWalTimelineV2(
    rehearsalRoot: root.path,
    timelineDirectory: store.path,
    commit: commit,
    outputRoot: replays.path,
  ).then((directory) => p.join(directory, 'application.sqlite'));

  Future<String> stateAt(int commit) async => _state(await replay(commit));

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lwt-');
    await File(p.join(root.path, '.practice-process-test')).create();
    replays = await Directory(p.join(root.path, 'replays')).create();
    store = await Directory(p.join(root.path, 'timeline')).create();
    source = p.join(root.path, 'application.sqlite');
    final app = await AppDatabaseService.createIsolated(source);
    try {
      app.isolatedConnection.execute('''
        CREATE TABLE transaction_sample(state TEXT NOT NULL);
        INSERT INTO transaction_sample VALUES('start');
      ''');
    } finally {
      app.dispose();
    }
    _sql(source, 'PRAGMA journal_mode=DELETE');
  });

  tearDown(() async {
    timeline?.close();
    timeline = null;
    await root.delete(recursive: true);
  });

  test('restores every global boundary across three WAL epochs', () async {
    final controller = timeline = await open();
    expect(controller.activeEpoch, 1);
    await expectLater(replay(0), throwsStateError);
    _sql(source, '''
      PRAGMA wal_autocheckpoint=1;
      UPDATE transaction_sample SET state='transient';
      UPDATE transaction_sample SET state='start';
    ''');
    expect(await controller.rotate(epoch: 1), 2);
    expect(controller.activeEpoch, 2);
    expect(await controller.rotate(epoch: 1), 2);
    _sql(source, '''
      BEGIN;
      UPDATE transaction_sample SET state='next';
      CREATE TABLE transactional_schema(id INTEGER PRIMARY KEY, data BLOB);
      INSERT INTO transactional_schema VALUES(2,x'ff00');
      COMMIT;
    ''');
    expect(await controller.rotate(epoch: 2), 3);
    _sql(source, "UPDATE transaction_sample SET state='end'");
    expect(await controller.seal(epoch: 3), 4);
    expect(await controller.seal(epoch: 3), 4);
    controller.close();
    await File(source).rename(p.join(root.path, 'offline.sqlite'));
    expect(await stateAt(0), 'start');
    expect(await stateAt(1), 'transient');
    expect(await stateAt(2), 'start');
    expect(await stateAt(3), 'next');
    expect(await stateAt(4), 'end');
    await expectLater(replay(5), throwsStateError);
    final db = sqlite3.open(await replay(4), mode: OpenMode.readOnly);
    try {
      expect(
        db
            .select('SELECT id, hex(data) FROM transactional_schema')
            .single
            .values,
        [2, 'FF00'],
      );
    } finally {
      db.dispose();
    }
  });

  test(
    'recovers a lost seal reply without creating another boundary',
    () async {
      final controller = timeline = await open();
      _sql(source, "UPDATE transaction_sample SET state='durable'");
      await expectLater(
        controller.rotate(
          epoch: 1,
          afterSeal: () async => throw StateError('lost reply'),
        ),
        throwsStateError,
      );
      expect(await stateAt(1), 'durable');
      expect(await controller.rotate(epoch: 1), 1);
      expect(controller.activeEpoch, 2);
      expect(await controller.rotate(epoch: 1), 1);
      controller.close();
      timeline = await open();
      expect(timeline!.activeEpoch, 3);
      expect(await timeline!.rotate(epoch: 2), 1);
      await expectLater(replay(2), throwsStateError);
    },
  );

  test(
    'requires exclusive timeline and quiescent practice ownership',
    () async {
      final controller = timeline = await open();
      await expectLater(open(), throwsA(isA<SqliteException>()));
      final owner = PracticeWriterOwnership.acquire(source);
      try {
        await expectLater(
          controller.rotate(epoch: 1),
          throwsA(isA<SqliteException>()),
        );
        expect(controller.activeEpoch, 1);
      } finally {
        owner.close();
      }
      expect(await controller.rotate(epoch: 1), 0);
      expect(await stateAt(0), 'start');
      final baselineCopy = await File(
        p.join(root.path, 'duplicate.sqlite'),
      ).create();
      controller.close();
      await expectLater(open(database: baselineCopy.path), throwsStateError);
    },
  );

  test(
    'rejects an epoch reset even if logical data has returned to baseline',
    () async {
      final controller = timeline = await open();
      _sql(source, '''
      UPDATE transaction_sample SET state='transient';
      UPDATE transaction_sample SET state='start';
    ''');
      expect(await controller.rotate(epoch: 1), 2);
      _sql(source, '''
      UPDATE transaction_sample SET state='lost';
      UPDATE transaction_sample SET state='start';
    ''');
      controller.close();
      _sql(source, 'PRAGMA journal_mode=DELETE');
      _sql(source, 'PRAGMA journal_mode=WAL');
      await expectLater(open(), throwsStateError);
      expect(await stateAt(1), 'transient');
      expect(await stateAt(2), 'start');
      await expectLater(replay(3), throwsStateError);
    },
  );

  test(
    'rotates only at the configured boundary and persists the policy',
    () async {
      const budget = LexiconApplicationWalBudgetV2(
        archiveBytesLimit: 2 * 1024 * 1024,
        rotateAtWalBytes: 16000,
      );
      final controller = timeline = await open(budget: budget);
      final initialBytes = await controller.archivePayloadBytes();
      expect(await controller.rotateIfNeeded(epoch: 1), isNull);
      expect(await controller.archivePayloadBytes(), initialBytes);
      _sql(source, "UPDATE transaction_sample SET state='first'");
      expect(await controller.rotateIfNeeded(epoch: 1), isNull);
      _sql(source, '''
      BEGIN;
      UPDATE transaction_sample SET state='second';
      CREATE TABLE extra_payload(value BLOB);
      INSERT INTO extra_payload VALUES(zeroblob(32768));
      COMMIT;
    ''');
      expect(await controller.rotateIfNeeded(epoch: 1), 2);
      expect(controller.activeEpoch, 2);
      expect(await controller.rotateIfNeeded(epoch: 1), 2);
      expect(await controller.rotateIfNeeded(epoch: 2), isNull);
      final archived = await controller.archivePayloadBytes();
      expect(archived, greaterThan(initialBytes));
      controller.close();
      final restarted = timeline = await open();
      expect(restarted.budget!.archiveBytesLimit, budget.archiveBytesLimit);
      expect(restarted.budget!.rotateAtWalBytes, budget.rotateAtWalBytes);
      expect(restarted.activeEpoch, 3);
      expect(await stateAt(1), 'first');
      expect(await stateAt(2), 'second');
    },
  );

  test('limits publication without losing a committed active WAL', () async {
    final baseline = await File(source).length();
    final budget = LexiconApplicationWalBudgetV2(
      archiveBytesLimit: baseline + 32000,
      rotateAtWalBytes: 10000,
    );
    final controller = timeline = await open(budget: budget);
    _sql(source, '''
      BEGIN;
      UPDATE transaction_sample SET state='over-budget';
      CREATE TABLE extra_payload(value BLOB);
      INSERT INTO extra_payload VALUES(zeroblob(65536));
      COMMIT;
    ''');
    final used = await controller.archivePayloadBytes();
    final file = File('$source-wal');
    final original = await file.readAsBytes();
    await expectLater(
      controller.rotateIfNeeded(epoch: 1),
      throwsA(
        isA<LexiconWalArchiveCapacityExceededV2>().having(
          (error) => error.used,
          'used bytes',
          used,
        ),
      ),
    );
    expect(await controller.archivePayloadBytes(), used);
    expect(await file.readAsBytes(), original);
    expect(controller.activeEpoch, 1);
    controller.close();
    await expectLater(
      open(),
      throwsA(isA<LexiconWalArchiveCapacityExceededV2>()),
    );
    expect(await file.readAsBytes(), original);
    timeline = await open(
      budget: LexiconApplicationWalBudgetV2(
        archiveBytesLimit: 2 * 1024 * 1024,
        rotateAtWalBytes: budget.rotateAtWalBytes,
      ),
    );
    expect(timeline!.activeEpoch, 2);
    expect(await stateAt(1), 'over-budget');
  });

  test(
    'seals before denying a successor epoch and counts failed staging',
    () async {
      final baseline = await File(source).length();
      final limit = baseline * 3 ~/ 2;
      final controller = timeline = await open(
        budget: LexiconApplicationWalBudgetV2(
          archiveBytesLimit: limit,
          rotateAtWalBytes: 5000,
        ),
      );
      final old = await controller.archivePayloadBytes();
      final staged = await Directory(
        p.join(store.path, 'wal-capture-abandoned', '.wal-partial'),
      ).create(recursive: true);
      await File(
        p.join(staged.path, 'committed.wal'),
      ).writeAsBytes(List.filled(31, 1));
      expect(await controller.archivePayloadBytes(), old + 31);
      _sql(source, "UPDATE transaction_sample SET state='sealed'");
      await expectLater(
        controller.rotateIfNeeded(epoch: 1),
        throwsA(isA<LexiconWalArchiveCapacityExceededV2>()),
      );
      final used = await controller.archivePayloadBytes();
      expect(used, greaterThan(old + 31));
      expect(used, lessThanOrEqualTo(limit));
      expect(await stateAt(1), 'sealed');
      expect(await File('$source-wal').exists(), isFalse);
      expect(await controller.seal(epoch: 1), 1);
      controller.close();
      await expectLater(
        open(
          budget: LexiconApplicationWalBudgetV2(
            archiveBytesLimit: limit - 1,
            rotateAtWalBytes: 5000,
          ),
        ),
        throwsStateError,
      );
      timeline = await open(
        budget: const LexiconApplicationWalBudgetV2(
          archiveBytesLimit: 2 * 1024 * 1024,
          rotateAtWalBytes: 5000,
        ),
      );
      expect(timeline!.activeEpoch, 2);
      expect(await stateAt(1), 'sealed');
    },
  );

  final dart = Platform.environment['LEXICON_WAL_TEST_DART'];
  for (final point in ['live', 'sealed']) {
    test(
      'cold restart after capture controller is killed at $point',
      () async {
        final child = await Process.start(dart!, [
          '--disable-dart-dev',
          '--packages=.dart_tool/package_config.json',
          'test/support/lexicon_wal_timeline_process.dart',
          root.path,
          point,
        ]);
        final errors = child.stderr.transform(utf8.decoder).join();
        int status;
        try {
          final ready = await child.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .first
              .timeout(const Duration(seconds: 25));
          expect(ready, '$point:${child.pid}');
          if (point == 'sealed') expect(await stateAt(2), 'child-last');
          expect(child.kill(ProcessSignal.sigkill), isTrue);
        } finally {
          child.kill(ProcessSignal.sigkill);
          status = await child.exitCode.timeout(const Duration(seconds: 10));
        }
        expect(status, isNot(0), reason: await errors);
        final restarted = timeline = await open();
        expect(restarted.activeEpoch, 2);
        expect(restarted.budget!.archiveBytesLimit, 1024 * 1024);
        expect(restarted.budget!.rotateAtWalBytes, 5000);
        expect(await restarted.rotate(epoch: 1), 2);
        _sql(source, "UPDATE transaction_sample SET state='after-restart'");
        expect(await restarted.rotateIfNeeded(epoch: 2), 3);
        expect(await restarted.archivePayloadBytes(), lessThan(1024 * 1024));
        expect(await stateAt(0), 'start');
        expect(await stateAt(1), 'child-first');
        expect(await stateAt(2), 'child-last');
        expect(await stateAt(3), 'after-restart');
        stdout.writeln(
          'WAL controller $point killed pid=${child.pid} exit=$status, global commits=3',
        );
      },
      skip: dart == null
          ? 'Set LEXICON_WAL_TEST_DART to the SDK executable'
          : false,
    );
  }
}

String _state(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    return db.select('SELECT state FROM transaction_sample').single['state']
        as String;
  } finally {
    db.dispose();
  }
}

void _sql(String path, String sql) {
  final db = sqlite3.open(path, mode: OpenMode.readWrite);
  try {
    db.execute(sql);
  } finally {
    db.dispose();
  }
}

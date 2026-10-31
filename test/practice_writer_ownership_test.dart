import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_writer_ownership.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_writer.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  const owner =
      '${PracticeWriterOwnership.ownerPrefix}11111111-1111-4111-8111-111111111111';
  late Directory temp;
  late AppDatabaseService database;
  late Database sql;
  late String backup;
  late String path;
  late String dart;
  late File kernel;
  late Directory compiled;

  setUpAll(() async {
    final configFile = File('.dart_tool/package_config.json').absolute;
    final config = jsonDecode(await configFile.readAsString()) as Map;
    final flutter = (config['packages'] as List).cast<Map>().singleWhere(
      (p) => p['name'] == 'flutter',
    );
    final root = '${flutter['rootUri']}'.replaceAll(RegExp(r'/$'), '');
    dart = configFile.uri
        .resolve('$root/')
        .resolve(
          '../../bin/cache/dart-sdk/bin/${Platform.isWindows ? 'dart.exe' : 'dart'}',
        )
        .toFilePath();
    compiled = await Directory.systemTemp.createTemp('practice-owner-kernel-');
    kernel = File('${compiled.path}/owner.dill');
    final result = await Process.run(dart, [
      'compile',
      'kernel',
      'test/test_support/practice_owner_process.dart',
      '-o',
      kernel.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout} ${result.stderr}');
  });
  tearDownAll(() async => compiled.delete(recursive: true));

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('practice-ownership-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => temp.path);
    AppLogService.instance.resetForTest();
    database = AppDatabaseService(WordbookImportService());
    await database.init();
    path = database.dbPath;
    backup = await database.createSafetyBackup(reason: 'ownership_test');
    final writer = await PracticeSessionWriter.open(
      path: path,
      backupPath: backup,
    );
    await writer.close();
    sql = sqlite3.open(path);
  });
  tearDown(() async {
    database.dispose();
    sql.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await temp.delete(recursive: true);
  });

  test(
    'mutex survives idle lease release and blocks another same-process owner',
    () async {
      final writer = await PracticeSessionWriter.open(
        path: path,
        backupPath: backup,
      );
      try {
        await writer.release();
        expect(sql.select('SELECT * FROM practice_writer_lease'), isEmpty);
        expect(
          () => PracticeWriterOwnership.acquire(path),
          throwsA(isA<SqliteException>()),
        );
        await expectLater(
          PracticeSessionWriter.open(path: path, backupPath: backup),
          throwsA(isA<PracticeWriterException>()),
        );
        await writer.acquire();
        expect(
          sql.select('SELECT owner FROM practice_writer_lease').single['owner'],
          startsWith(PracticeWriterOwnership.ownerPrefix),
        );
      } finally {
        await writer.close();
      }
      final lock = PracticeWriterOwnership.acquire(path);
      lock.close();
    },
  );

  test(
    'startup refuses legacy ownership and preserves the raw lease',
    () async {
      sql.execute('INSERT INTO practice_writer_lease(id,owner) VALUES(1,?)', [
        'legacy-owner',
      ]);
      final reopened = AppDatabaseService(WordbookImportService());
      await expectLater(reopened.init(), throwsStateError);
      expect(
        sql.select('SELECT owner FROM practice_writer_lease').single['owner'],
        'legacy-owner',
      );
      sql.execute('DELETE FROM practice_writer_lease');
    },
  );

  test('malformed or future owner markers are never auto-recovered', () {
    for (final value in [
      'sqlite-mutex-v1:invalid',
      'sqlite-mutex-v2:11111111-1111-4111-8111-111111111111',
    ]) {
      sql.execute('INSERT INTO practice_writer_lease(id,owner) VALUES(1,?)', [
        value,
      ]);
      expect(() => recoverPracticeWriterOwnership(sql, path), throwsStateError);
      expect(
        sql.select('SELECT owner FROM practice_writer_lease').single['owner'],
        value,
      );
      sql.execute('DELETE FROM practice_writer_lease');
    }
  });

  test(
    'future schema and failed cleanup preserve recoverable lease for retry',
    () {
      sql.execute('INSERT INTO practice_writer_lease(id,owner) VALUES(1,?)', [
        owner,
      ]);
      sql.execute('UPDATE practice_ledger_version SET version=999');
      expect(() => recoverPracticeWriterOwnership(sql, path), throwsStateError);
      expect(
        sql.select('SELECT owner FROM practice_writer_lease').single['owner'],
        owner,
      );
      sql.execute('UPDATE practice_ledger_version SET version=1');
      sql.execute(
        "CREATE TRIGGER fail_recovery BEFORE DELETE ON practice_writer_lease BEGIN SELECT RAISE(ABORT,'recovery failure'); END",
      );
      expect(
        () => recoverPracticeWriterOwnership(sql, path),
        throwsA(isA<SqliteException>()),
      );
      expect(
        sql.select('SELECT owner FROM practice_writer_lease').single['owner'],
        owner,
      );
      sql.execute('DROP TRIGGER fail_recovery');
      recoverPracticeWriterOwnership(sql, path);
      expect(sql.select('SELECT * FROM practice_writer_lease'), isEmpty);
    },
  );

  test(
    'startup failure releases mutex and cannot delete another owner',
    () async {
      final bad = File('${temp.path}/bad.db')..writeAsStringSync('invalid');
      await expectLater(
        PracticeSessionWriter.open(path: path, backupPath: bad.path),
        throwsA(isA<PracticeWriterException>()),
      );
      final writer = await PracticeSessionWriter.open(
        path: path,
        backupPath: backup,
      );
      try {
        final before = sql
            .select('SELECT owner FROM practice_writer_lease')
            .single['owner'];
        await expectLater(
          PracticeSessionWriter.open(path: path, backupPath: bad.path),
          throwsA(isA<PracticeWriterException>()),
        );
        expect(
          sql.select('SELECT owner FROM practice_writer_lease').single['owner'],
          before,
        );
      } finally {
        await writer.close();
      }
    },
  );

  for (final journal in ['DELETE', 'WAL']) {
    for (final phase in ['hold', 'transaction']) {
      test(
        '$journal independent process $phase: live lock rejected, abrupt exit safely recovered at startup',
        () async {
          database.dispose();
          sql.execute('PRAGMA journal_mode=$journal');
          sql.execute(
            "INSERT INTO settings(key,value) VALUES('ownership-preserved','original')",
          );
          final child = await Process.start(dart, [kernel.path, path, phase]);
          final errors = child.stderr.transform(utf8.decoder).join();
          addTearDown(() async {
            child.kill();
            await child.exitCode;
          });
          final ready = await child.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .first
              .timeout(const Duration(seconds: 20));
          expect(ready, 'READY');
          final active = AppDatabaseService(WordbookImportService());
          await expectLater(active.init(), throwsA(isA<SqliteException>()));
          expect(
            sql
                .select('SELECT owner FROM practice_writer_lease')
                .single['owner'],
            owner,
          );
          expect(child.kill(), true);
          expect(await child.exitCode, isNot(0));
          expect(await errors, isEmpty);
          database = active;
          await database.init();
          expect(sql.select('SELECT * FROM practice_writer_lease'), isEmpty);
          expect(database.getSetting('ownership-preserved'), 'original');
          expect(database.getSetting('ownership-fault'), isNull);
          database.setSetting('practiceDashboard', '{}');
          expect(database.getSetting('practiceDashboard'), '{}');
        },
      );
    }
  }
}

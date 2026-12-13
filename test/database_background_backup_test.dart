import 'dart:io';
import 'package:sqlite3/sqlite3.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory root;
  late AppDatabaseService db;
  setUp(() async {
    root = Directory.systemTemp.createTempSync('backup-service-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => root.path);
    db = AppDatabaseService(WordbookImportService());
    await db.init();
  });
  tearDown(() async {
    db.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });
  test(
    'opening after the live database was moved recovers original data',
    () async {
      db.setSetting('restore-origin', 'local data');
      final databasePath = db.dbPath;
      db.dispose();
      final pending = File('$databasePath.restore_pending');
      await File(databasePath).rename(pending.path);

      db = AppDatabaseService(WordbookImportService());
      final otherConnection = sqlite3.open('$databasePath.restore_lock');
      try {
        otherConnection.execute('BEGIN EXCLUSIVE');
        await expectLater(db.init(), throwsA(isA<SqliteException>()));
        expect(await pending.exists(), isTrue);
        expect(await File(databasePath).exists(), isFalse);
      } finally {
        otherConnection.dispose();
      }
      await db.init();
      expect(db.getSetting('restore-origin'), 'local data');
      expect(await pending.exists(), isFalse);
      expect(await File(databasePath).exists(), isTrue);
    },
  );

  test('background backup retains reason and can restore settings', () async {
    db.setSetting('backup-test', 'original');
    final path = await db.createSafetyBackup(reason: 'test_reason');
    final snapshot = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      expect(
        snapshot.select('PRAGMA journal_mode').single.values.single,
        'delete',
      );
    } finally {
      snapshot.dispose();
    }
    expect((await db.listSafetyBackups()).single.reason, 'test_reason');
    db.setSetting('backup-test', 'changed');
    await db.restoreSafetyBackup(path);
    expect(db.getSetting('backup-test'), 'original');
    final restored = sqlite3.open(db.dbPath, mode: OpenMode.readOnly);
    try {
      expect(
        restored.select('PRAGMA journal_mode').single.values.single,
        'wal',
      );
      expect(
        restored.select('PRAGMA integrity_check').single.values.single,
        'ok',
      );
    } finally {
      restored.dispose();
    }
  });
  test(
    'restore preview freezes WAL content and releases cancelled snapshots',
    () async {
      db.setSetting('backup-test', 'backup');
      final path = await db.createSafetyBackup(reason: 'test_preview');
      final source = sqlite3.open(path);
      addTearDown(source.dispose);
      source.execute('PRAGMA journal_mode=WAL');
      void write(String value) => source.execute(
        'UPDATE settings SET value=? WHERE key=?',
        [value, 'backup-test'],
      );

      Iterable<FileSystemEntity> previews() => root.listSync().where(
        (entry) => entry.uri.pathSegments.any(
          (part) => part.startsWith('restore_preview_'),
        ),
      );

      write('at preview');
      db.setSetting('backup-test', 'current');
      final cancelled = await db.prepareSafetyBackupRestore(path);
      expect(previews(), hasLength(1));
      await cancelled.release();
      expect(previews(), isEmpty);
      await expectLater(
        db.restoreSafetyBackup(path, preview: cancelled),
        throwsStateError,
      );
      expect(db.getSetting('backup-test'), 'current');

      final confirmed = await db.prepareSafetyBackupRestore(path);
      try {
        write('late WAL change');
        await db.restoreSafetyBackup(path, preview: confirmed);
        expect(db.getSetting('backup-test'), 'at preview');
        await expectLater(
          db.restoreSafetyBackup(path, preview: confirmed),
          throwsStateError,
        );
      } finally {
        await confirmed.release();
      }
      expect(previews(), isEmpty);
    },
  );
  test(
    'startup converts a closed DELETE database to WAL without losing settings',
    () async {
      db.setSetting('journal-contract', 'preserved');
      final path = db.dbPath;
      db.dispose();
      final source = sqlite3.open(path);
      try {
        expect(
          source.select('PRAGMA journal_mode=DELETE').single.values.single,
          'delete',
        );
      } finally {
        source.dispose();
      }
      await db.init();
      expect(db.getSetting('journal-contract'), 'preserved');
      final reopened = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        expect(
          reopened.select('PRAGMA journal_mode').single.values.single,
          'wal',
        );
        expect(
          reopened.select('PRAGMA integrity_check').single.values.single,
          'ok',
        );
      } finally {
        reopened.dispose();
      }
    },
  );
  test(
    'locked DELETE conversion fails closed and can retry after reader exits',
    () async {
      db.setSetting('journal-contract', 'preserved');
      final path = db.dbPath;
      db.dispose();
      final reader = sqlite3.open(path);
      try {
        reader.execute('PRAGMA journal_mode=DELETE');
        reader.execute('BEGIN');
        expect(
          reader
              .select("SELECT value FROM settings WHERE key='journal-contract'")
              .single['value'],
          'preserved',
        );
        await expectLater(
          db.init(),
          throwsA(
            isA<SqliteException>().having((e) => e.resultCode, 'busy', 5),
          ),
        );
        expect(db.supportsAtomicPracticePersistence, isFalse);
        expect(
          reader.select('PRAGMA journal_mode').single.values.single,
          'delete',
        );
        reader.execute('ROLLBACK');
      } finally {
        reader.dispose();
      }
      await db.init();
      expect(db.getSetting('journal-contract'), 'preserved');
      final reopened = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        expect(
          reopened.select('PRAGMA journal_mode').single.values.single,
          'wal',
        );
        expect(
          reopened.select('PRAGMA integrity_check').single.values.single,
          'ok',
        );
      } finally {
        reopened.dispose();
      }
    },
  );
  test('overlapping backup and restore cannot enter maintenance', () async {
    final first = db.createSafetyBackup();
    await expectLater(db.createSafetyBackup(), throwsStateError);
    await expectLater(db.restoreSafetyBackup('unused'), throwsStateError);
    expect(File(await first).existsSync(), isTrue);
    expect(File(await db.createSafetyBackup()).existsSync(), isTrue);
  });
  test(
    'dispose during preparation fails safely and releases connection',
    () async {
      final pending = db.createSafetyBackup();
      db.dispose();
      await expectLater(pending, throwsStateError);
      expect(db.supportsAtomicPracticePersistence, isFalse);
      expect(await db.listSafetyBackups(), isEmpty);
    },
  );
  test(
    'failed sanitization releases maintenance for a successful retry',
    () async {
      db.setSetting('playConfig', 'invalid');
      await expectLater(db.createSafetyBackup(), throwsStateError);
      expect(await db.listSafetyBackups(), isEmpty);
      db.setSetting('playConfig', '{}');
      expect(File(await db.createSafetyBackup()).existsSync(), isTrue);
    },
  );
  test('uncommitted source transaction refuses backup and restore', () async {
    final backup = await db.createSafetyBackup();
    final path = db.dbPath;
    db.dispose();
    final sql = sqlite3.open(path);
    db = AppDatabaseService.forPracticeWriter(sql, path);
    sql.execute('BEGIN IMMEDIATE');
    sql.execute(
      "INSERT INTO settings(key,value) VALUES('uncommitted-test','keep')",
    );
    try {
      await expectLater(db.createSafetyBackup(), throwsStateError);
      await expectLater(db.restoreSafetyBackup(backup), throwsStateError);
      expect(sql.autocommit, isFalse);
      expect(db.getSetting('uncommitted-test'), 'keep');
    } finally {
      sql.execute('ROLLBACK');
    }
    expect(await db.listSafetyBackups(), hasLength(1));
    expect(db.getSetting('uncommitted-test'), isNull);
    expect(File(await db.createSafetyBackup()).existsSync(), isTrue);
  });

  test('restore holds maintenance gate before its first await', () async {
    final path = await db.createSafetyBackup();
    final restoring = db.restoreSafetyBackup(path);
    await expectLater(db.createSafetyBackup(), throwsStateError);
    await expectLater(db.restoreSafetyBackup(path), throwsStateError);
    await restoring;
    expect(File(await db.createSafetyBackup()).existsSync(), isTrue);
  });
  test(
    'dispose waits for an active worker to finish its owned snapshot',
    () async {
      final sql = sqlite3.open(db.dbPath);
      try {
        sql.execute('CREATE TABLE backup_payload(value BLOB)');
        sql.execute('INSERT INTO backup_payload VALUES(zeroblob(16777216))');
      } finally {
        sql.dispose();
      }
      var completed = false;
      final pending = db.createSafetyBackup().whenComplete(
        () => completed = true,
      );
      final directory = Directory('${root.path}/backups');
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      var workerStarted = false;
      while (!completed && DateTime.now().isBefore(deadline)) {
        if (directory.existsSync() &&
            directory.listSync().whereType<Directory>().isNotEmpty) {
          workerStarted = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      if (!workerStarted) {
        await pending;
        fail('Did not observe the active snapshot worker');
      }
      db.dispose();
      expect(db.supportsAtomicPracticePersistence, isTrue);
      final path = await pending;
      expect(db.supportsAtomicPracticePersistence, isFalse);
      final snapshot = sqlite3.open(path);
      try {
        expect(
          snapshot
              .select('SELECT length(value) AS n FROM backup_payload')
              .single['n'],
          16777216,
        );
        expect(
          snapshot.select('PRAGMA integrity_check').single.values.single,
          'ok',
        );
      } finally {
        snapshot.dispose();
      }
      expect(directory.listSync().whereType<Directory>(), isEmpty);
    },
  );
}

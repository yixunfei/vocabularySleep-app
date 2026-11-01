import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/background_safety_snapshot.dart';

void main() {
  late Directory root;
  late Database source;
  late String sourcePath;
  setUp(() {
    root = Directory.systemTemp.createTempSync('snapshot-test-');
    sourcePath = '${root.path}/source.db';
    source = sqlite3.open(sourcePath);
    source.execute('PRAGMA journal_mode=WAL');
    source.execute('CREATE TABLE settings(key TEXT PRIMARY KEY,value TEXT)');
    source.execute('CREATE TABLE answers(id INTEGER PRIMARY KEY)');
    source.execute('INSERT INTO answers VALUES(1)');
  });
  tearDown(() {
    source.dispose();
    root.deleteSync(recursive: true);
  });
  Future<String> backup() => createBackgroundSafetySnapshot(
    sourcePath: sourcePath,
    backupDirectory: '${root.path}/backups',
    fileStem: 'vocabulary_test',
  );
  test(
    'copies committed WAL and strips keys without changing the source',
    () async {
      const secret = 'unique-backup-secret-12345';
      source.execute('INSERT INTO settings VALUES(?,?)', [
        'playConfig',
        jsonEncode({
          'tts': {'apiKey': secret},
          'other': 7,
        }),
      ]);
      final path = await backup();
      final copy = sqlite3.open(path);
      try {
        expect(copy.select('SELECT id FROM answers').single['id'], 1);
        expect(
          copy.select('SELECT value FROM settings').single['value'],
          contains('"apiKey":null'),
        );
        expect(
          source.select('SELECT value FROM settings').single['value'],
          contains(secret),
        );
        expect(
          latin1.decode(File(path).readAsBytesSync()),
          isNot(contains(secret)),
        );
      } finally {
        copy.dispose();
      }
    },
  );
  test('rejects malformed credentials and publishes no backup', () async {
    source.execute("INSERT INTO settings VALUES('playConfig','malformed')");
    await expectLater(backup(), throwsA(isA<StateError>()));
    expect(Directory('${root.path}/backups').listSync(), isEmpty);
    expect(source.select('SELECT id FROM answers'), hasLength(1));
  });
  test(
    'rejects active writer snapshot and preserves the source lease',
    () async {
      source.execute('CREATE TABLE practice_writer_lease(owner TEXT)');
      source.execute("INSERT INTO practice_writer_lease VALUES('active')");
      await expectLater(backup(), throwsA(isA<StateError>()));
      expect(Directory('${root.path}/backups').listSync(), isEmpty);
      expect(
        source.select('SELECT owner FROM practice_writer_lease'),
        hasLength(1),
      );
    },
  );
  test('WAL snapshot excludes an uncommitted transaction', () async {
    source.execute('BEGIN IMMEDIATE');
    source.execute('INSERT INTO answers VALUES(2)');
    try {
      final copy = sqlite3.open(await backup());
      try {
        expect(copy.select('SELECT id FROM answers').map((r) => r['id']), [1]);
        expect(source.select('SELECT id FROM answers'), hasLength(2));
      } finally {
        copy.dispose();
      }
    } finally {
      source.execute('ROLLBACK');
    }
  });

  test('DELETE snapshots preserve committed records', () async {
    source.execute('PRAGMA journal_mode=DELETE');
    final copy = sqlite3.open(await backup());
    try {
      expect(copy.select('SELECT id FROM answers').single['id'], 1);
      expect(copy.select('PRAGMA integrity_check').single.values.single, 'ok');
    } finally {
      copy.dispose();
    }
  });

  test(
    'exclusive lock can be released on caller isolate while backup waits',
    () async {
      source.execute('PRAGMA journal_mode=DELETE');
      source.execute('BEGIN EXCLUSIVE');
      var released = false;
      final release = Future<void>.delayed(
        const Duration(milliseconds: 200),
        () {
          source.execute('ROLLBACK');
          released = true;
        },
      );
      try {
        final path = await backup();
        expect(released, isTrue);
        expect(File(path).existsSync(), isTrue);
      } finally {
        await release;
      }
    },
  );

  test(
    'parallel snapshots use unique names and preserve old backups',
    () async {
      final dir = Directory('${root.path}/backups')..createSync();
      final old = File('${dir.path}/old.db')..writeAsStringSync('keep');
      final paths = await Future.wait([backup(), backup(), backup()]);
      expect(paths.toSet(), hasLength(3));
      expect(old.readAsStringSync(), 'keep');
      expect(dir.listSync().whereType<Directory>(), isEmpty);
      for (final path in paths) {
        final copy = sqlite3.open(path);
        try {
          expect(copy.select('SELECT id FROM answers'), hasLength(1));
        } finally {
          copy.dispose();
        }
      }
    },
  );

  test('missing source is not created and publishes nothing', () async {
    final absent = '${root.path}/absent.db';
    await expectLater(
      createBackgroundSafetySnapshot(
        sourcePath: absent,
        backupDirectory: '${root.path}/backups',
        fileStem: 'missing',
      ),
      throwsA(isA<SqliteException>()),
    );
    expect(File(absent).existsSync(), isFalse);
    expect(Directory('${root.path}/backups').listSync(), isEmpty);
  });
  test('exclusive lock timeout leaves no published or staged backup', () async {
    source.execute('PRAGMA journal_mode=DELETE');
    source.execute('BEGIN EXCLUSIVE');
    try {
      await expectLater(backup(), throwsA(isA<SqliteException>()));
      expect(Directory('${root.path}/backups').listSync(), isEmpty);
    } finally {
      source.execute('ROLLBACK');
    }
    // Failure does not poison the next attempt.
    expect(File(await backup()).existsSync(), isTrue);
  });
}

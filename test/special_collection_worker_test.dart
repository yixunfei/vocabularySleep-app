import 'dart:io';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/learning/special_collection_worker.dart';

void main() {
  late Directory root;
  late String path;
  setUp(() {
    root = Directory.systemTemp.createTempSync('special-collection-');
    path = '${root.path}/words.db';
    final sql = sqlite3.open(path);
    try {
      sql.execute('CREATE TABLE wordbooks(id INTEGER PRIMARY KEY)');
      sql.execute('INSERT INTO wordbooks VALUES (1),(2),(3)');
      // Deliberately no content columns: UID rows must never hydrate entries.
      sql.execute(
        'CREATE TABLE words(id INTEGER PRIMARY KEY, '
        'wordbook_id INTEGER, entry_uid TEXT)',
      );
      final insert = sql.prepare('INSERT INTO words VALUES (?,?,?)');
      try {
        for (var i = 0; i < 203; i++) {
          insert.execute([i * 3 - 6, 1, '  uid$i  ']);
        }
        for (var i = 0; i < 200; i++) {
          insert.execute([1000 + i * 2, 2, 'task$i']);
        }
      } finally {
        insert.dispose();
      }
    } finally {
      sql.dispose();
    }
  });
  tearDown(() => root.deleteSync(recursive: true));

  test(
    'complete sparse cursor pages, sanitized UID and immutable results',
    () async {
      final before = sha256.convert(File(path).readAsBytesSync());
      final result = await readSpecialCollectionsInBackground(
        databasePath: path,
        favoriteBookId: 1,
        taskBookId: 2,
      );
      expect(result.favorites, {for (var i = 0; i < 203; i++) 'entry:uid$i'});
      expect(result.tasks, {for (var i = 0; i < 200; i++) 'entry:task$i'});
      expect(() => result.favorites.clear(), throwsUnsupportedError);
      expect(() => result.tasks.clear(), throwsUnsupportedError);
      expect(
        jsonDecode(utf8.decode(result.favoriteSetting!.utf8Bytes)),
        (result.favorites.toList()..sort()),
      );
      expect(
        () => result.favoriteSetting!.utf8Bytes[0] = 0,
        throwsUnsupportedError,
      );
      expect(sha256.convert(File(path).readAsBytesSync()), before);
    },
  );

  test(
    'absent and empty books are distinct from missing requested books',
    () async {
      final empty = await readSpecialCollectionsInBackground(
        databasePath: path,
        favoriteBookId: null,
        taskBookId: 3,
      );
      expect(empty.favorites, isEmpty);
      expect(empty.tasks, isEmpty);
      await expectLater(
        readSpecialCollectionsInBackground(
          databasePath: path,
          favoriteBookId: 1,
          taskBookId: 999,
        ),
        throwsA(isA<StateError>()),
      );
      final retry = await readSpecialCollectionsInBackground(
        databasePath: path,
        favoriteBookId: 1,
        taskBookId: 2,
      );
      expect(retry.favorites, hasLength(203));
    },
  );

  test('missing source fails without creating a database', () async {
    final missing = '${root.path}/missing.db';
    await expectLater(
      readSpecialCollectionsInBackground(
        databasePath: missing,
        favoriteBookId: 1,
        taskBookId: 2,
      ),
      throwsA(isA<SqliteException>()),
    );
    expect(File(missing).existsSync(), isFalse);
  });
}

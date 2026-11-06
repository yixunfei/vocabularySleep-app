import 'dart:async';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/practice_collection_request.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_collection_preparation.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_collection_worker.dart';

void main() {
  late Directory root;
  late String path;
  setUp(() {
    root = Directory.systemTemp.createTempSync('collection_worker_');
    path = '${root.path}/words.db';
    final db = sqlite3.open(path);
    try {
      db.execute(
        'CREATE TABLE words(id INTEGER PRIMARY KEY,wordbook_id INTEGER,'
        'word TEXT,entry_uid TEXT,primary_gloss TEXT,meaning TEXT)',
      );
      final insert = db.prepare('INSERT INTO words VALUES (?,7,?,?,?,NULL)');
      try {
        for (var i = 1; i <= 520; i++) {
          insert.execute([i, 'word$i', i.isOdd ? 'uid$i' : null, 'gloss$i']);
        }
      } finally {
        insert.dispose();
      }
    } finally {
      db.dispose();
    }
  });
  tearDown(() => root.deleteSync(recursive: true));

  PracticeCollectionRequest request({List<int>? ids, int book = 7}) =>
      PracticeCollectionRequest(
        databasePath: path,
        wordbookId: book,
        orderedIds: ids ?? [for (var i = 520; i > 0; i--) i, 1],
        taskKeys: {'entry:uid1'},
        favoriteKeys: {'word:word520|gloss:gloss520', 'entry:uid1'},
      );

  test(
    'readonly worker preserves both sets, duplicates and request snapshots',
    () async {
      final before = sha256.convert(File(path).readAsBytesSync());
      final ids = [for (var i = 520; i > 0; i--) i, 1];
      final tasks = {'entry:uid1'}, favorites = {'word:word520|gloss:gloss520'};
      final input = PracticeCollectionRequest(
        databasePath: path,
        wordbookId: 7,
        orderedIds: ids,
        taskKeys: tasks,
        favoriteKeys: favorites,
      );
      ids.clear();
      tasks.clear();
      favorites.clear();
      final result = await runPracticeCollectionsInBackground(input);
      expect(result.taskIds, [1, 1]);
      expect(result.favoriteIds, [520]);
      expect(() => input.orderedIds.clear(), throwsUnsupportedError);
      expect(() => input.taskKeys.clear(), throwsUnsupportedError);
      expect(() => result.taskIds.clear(), throwsUnsupportedError);
      expect(sha256.convert(File(path).readAsBytesSync()), before);
    },
  );

  test('wrong owner and missing tail fail, later read succeeds', () async {
    await expectLater(
      runPracticeCollectionsInBackground(request(book: 8)),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      runPracticeCollectionsInBackground(
        request(ids: [for (var i = 1; i <= 521; i++) i]),
      ),
      throwsA(isA<StateError>()),
    );
    final valid = await runPracticeCollectionsInBackground(request());
    expect(valid.favoriteIds, [520, 1, 1]);
  });

  test('obsolete successes and errors are rejected without fallback', () async {
    var current = false, calls = 0;
    final completion = Completer<PracticeCollectionIds>();
    Future<PracticeCollectionIds> run(PracticeCollectionRequest _) {
      calls++;
      return completion.future;
    }

    expect(
      await preparePracticeCollections(
        request(),
        isCurrent: () => current,
        run: run,
      ),
      isNull,
    );
    expect(calls, 0);
    current = true;
    final pending = preparePracticeCollections(
      request(),
      isCurrent: () => current,
      run: run,
    );
    current = false;
    completion.complete(PracticeCollectionIds(taskIds: [1], favoriteIds: []));
    expect(await pending, isNull);
    expect(calls, 1);
    current = true;
    final error = Completer<PracticeCollectionIds>();
    final failing = preparePracticeCollections(
      request(),
      isCurrent: () => current,
      run: (_) => error.future,
    );
    current = false;
    error.completeError(StateError('obsolete'));
    expect(await failing, isNull);
    await expectLater(
      preparePracticeCollections(
        request(),
        isCurrent: () => true,
        run: (_) async => throw StateError('current'),
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      (await preparePracticeCollections(
        request(),
        isCurrent: () => true,
      ))!.taskIds,
      [1, 1],
    );
  });
}

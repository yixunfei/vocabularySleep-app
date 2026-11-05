import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_query_worker.dart';

void main() {
  test('explicit index exceeds 100000 and preserves bounded ranges', () async {
    final root = await Directory.systemTemp.createTemp('word_index_');
    final path = '${root.path}/scope.sqlite';
    final db = sqlite3.open(path);
    try {
      db.execute('''CREATE TABLE words (
        id INTEGER PRIMARY KEY, wordbook_id INTEGER, word TEXT, meaning TEXT,
        entry_uid TEXT, primary_gloss TEXT, schema_version TEXT, sort_index INTEGER
      )''');
      db.execute('''WITH RECURSIVE seq(n) AS (
        SELECT 1 UNION ALL SELECT n+1 FROM seq WHERE n<100001
      ) INSERT INTO words(id,wordbook_id,word,sort_index)
      SELECT n,7,'word'||n,100001-n FROM seq''');
      final all = await loadWordbookLiteIndexInBackground(
        databasePath: path,
        wordbookId: 7,
        limit: -1,
      );
      expect(all.orderedIds, [for (var i = 100001; i > 0; i--) i]);
      expect(all.entries, hasLength(60));
      final range = await loadWordbookLiteIndexInBackground(
        databasePath: path,
        wordbookId: 7,
        limit: 101,
        offset: 99950,
      );
      expect(range.orderedIds, [for (var i = 51; i > 0; i--) i]);
      expect(range.entries.map((entry) => entry.id), range.orderedIds);
    } finally {
      db.dispose();
      await root.delete(recursive: true);
    }
  });

  test(
    'session snapshot preserves requested order across batches and edits',
    () async {
      final root = await Directory.systemTemp.createTemp('word_snapshot_');
      final path = '${root.path}/scope.sqlite';
      final db = sqlite3.open(path);
      try {
        db.execute('''CREATE TABLE words (
        id INTEGER PRIMARY KEY, wordbook_id INTEGER, word TEXT, meaning TEXT,
        entry_uid TEXT, primary_gloss TEXT, schema_version TEXT, sort_index INTEGER
      )''');
        db.execute('BEGIN');
        final insert = db.prepare(
          'INSERT INTO words(id,wordbook_id,word,sort_index) VALUES (?,7,?,?)',
        );
        for (var i = 1; i <= 250; i++) {
          insert.execute([i, 'word$i', i]);
        }
        insert.dispose();
        db.execute('COMMIT');
        final ids = [for (var i = 250; i > 0; i--) i, 250];
        final snapshot = await loadWordbookSnapshotInBackground(
          databasePath: path,
          wordbookId: 7,
          orderedIds: ids,
        );
        expect(snapshot.map((entry) => entry.id), ids);
        db.execute('DELETE FROM words WHERE id=150');
        expect(snapshot[100].word, 'word150');
        await expectLater(
          loadWordbookSnapshotInBackground(
            databasePath: path,
            wordbookId: 7,
            orderedIds: ids,
          ),
          throwsStateError,
        );
        await expectLater(
          loadWordbookSnapshotInBackground(
            databasePath: path,
            wordbookId: 8,
            orderedIds: [1],
          ),
          throwsStateError,
        );
        expect(
          await loadWordbookSnapshotInBackground(
            databasePath: path,
            wordbookId: 7,
            orderedIds: [],
          ),
          isEmpty,
        );
      } finally {
        db.dispose();
        await root.delete(recursive: true);
      }
    },
  );
}

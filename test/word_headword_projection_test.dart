import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';

void main() {
  test(
    'headword batches preserve order, duplicates, sanitization and book isolation',
    () {
      final sql = sqlite3.openInMemory();
      try {
        sql.execute(
          'CREATE TABLE words(id INTEGER PRIMARY KEY,wordbook_id INTEGER,word TEXT)',
        );
        final insert = sql.prepare('INSERT INTO words VALUES (?,7,?)');
        final raw = {for (var i = 1; i <= 520; i++) i: '  word$i\\n  尾词  '};
        for (final item in raw.entries) {
          insert.execute([item.key, item.value]);
        }
        insert.dispose();
        sql.execute("INSERT INTO words VALUES (999,8,'other')");
        final db = AppDatabaseService.forPracticeWriter(sql, ':memory:');
        final ids = [for (var i = 520; i > 0; i--) i, 1, 520];
        expect(db.getWordHeadwordsByIds(7, ids), [
          for (final id in ids) sanitizeDisplayText(raw[id]!),
        ]);
        expect(db.getWordHeadwordsByIds(7, []), isEmpty);
        expect(() => db.getWordHeadwordsByIds(7, [999]), throwsStateError);
        expect(() => db.getWordHeadwordsByIds(7, [521]), throwsStateError);
        sql.execute('DELETE FROM words WHERE id=1');
        expect(() => db.getWordHeadwordsByIds(7, [1]), throwsStateError);
      } finally {
        sql.dispose();
      }
    },
  );
  test(
    'indexed projection rejects incomplete loaders without touching row cache',
    () {
      final words = IndexedWordEntries(
        orderedIds: [1, 2],
        initialEntries: const [],
        loadIds: (_) => throw StateError('unexpected rows'),
        loadHeadwords: (_) => ['one'],
      );
      expect(words.headwordsAt([]), isEmpty);
      expect(() => words.headwordsAt([0, 1]), throwsStateError);
      expect(words.retainedWordCount, 0);
    },
  );
}

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';

void main() {
  late Database sql;
  late AppDatabaseService service;
  setUp(() {
    sql = sqlite3.openInMemory();
    sql.execute(
      'CREATE TABLE words(id INTEGER PRIMARY KEY, wordbook_id INTEGER, word TEXT)',
    );
    sql.execute('CREATE INDEX idx_words_wordbook ON words(wordbook_id)');
    final insert = sql.prepare('INSERT INTO words VALUES(?,1,?)');
    try {
      for (var id = 1; id <= 1100; id++) {
        insert.execute([id, 'word$id']);
      }
    } finally {
      insert.dispose();
    }
    service = AppDatabaseService.forPracticeWriter(sql, ':memory:');
  });
  tearDown(() => sql.dispose());

  test(
    'headwords preserve reverse order and duplicates across batch sizes',
    () {
      for (final size in [0, 1, 499, 500, 501, 1000, 1001]) {
        final ids = [for (var i = 0; i < size; i++) 1100 - i % 499];
        expect(service.getWordHeadwordsByIds(1, ids), [
          for (final id in ids) 'word$id',
        ]);
      }
    },
  );

  test('projection sees edits and releases statements after late failure', () {
    final ids = List.generate(1001, (i) => i + 1);
    expect(service.getWordHeadwordsByIds(1, ids), hasLength(1001));
    sql.execute('UPDATE words SET word=? WHERE id=1', [r'  changed\nvalue  ']);
    expect(service.getWordHeadwordsByIds(1, [1]), ['changed\nvalue']);
    sql.execute('DELETE FROM words WHERE id=1001');
    expect(() => service.getWordHeadwordsByIds(1, ids), throwsStateError);
    // This is after a full-batch statement and a tail statement were used.
    sql.execute('DROP INDEX idx_words_wordbook');
    sql.execute("INSERT INTO words VALUES(1001,1,'restored')");
    expect(service.getWordHeadwordsByIds(1, ids).last, 'restored');
    expect(() => service.getWordHeadwordsByIds(2, [1]), throwsStateError);
    expect(service.getWordHeadwordsByIds(1, [1]), ['changed\nvalue']);
  });
}

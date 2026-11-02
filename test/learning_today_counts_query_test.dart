import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory temp;
  late AppDatabaseService database;
  late Database sql;
  late int book;
  late int word;
  late int other;
  final now = DateTime(2026, 11, 2, 12);

  void event(int id, String kind, String date) => sql.execute(
    'INSERT INTO word_memory_events(word_id,event_kind,created_at) VALUES (?,?,?)',
    [id, kind, date],
  );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('today-count-query-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => temp.path);
    AppLogService.instance.resetForTest();
    database = AppDatabaseService(WordbookImportService());
    await database.init();
    sql = sqlite3.open(database.dbPath);
    final books = database.getWordbooks();
    book = books.first.id;
    final otherBook = books.last.id;
    expect(otherBook, isNot(book));
    for (final id in [book, otherBook]) {
      sql.execute(
        'INSERT INTO words(wordbook_id,word,search_word,search_word_compact) '
        "VALUES (?,'sample','sample','sample')",
        [id],
      );
    }
    word =
        sql.select('SELECT id FROM words WHERE wordbook_id=?', [
              book,
            ]).single['id']
            as int;
    other =
        sql.select('SELECT id FROM words WHERE wordbook_id=?', [
              otherBook,
            ]).single['id']
            as int;
    event(word, 'remembered', '2026-11-02T00:00:00.000');
    event(word, 'weak', '2026-11-02T23:59:59.999999');
    event(word, 'remembered', '2026-11-01T23:59:59.999999');
    event(word, 'weak', '2026-11-03T00:00:00.000');
    event(word, 'reset', '2026-11-02T12:00:00.000');
    event(other, 'remembered', '2026-11-02T12:00:00.000');
  });

  tearDown(() async {
    sql.dispose();
    database.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await temp.delete(recursive: true);
  });

  for (final count in [0, 4091, 4092, 4093, 5000]) {
    test(
      'day and book boundaries match original query with $count extra events',
      () {
        sql.execute('BEGIN');
        for (var i = 0; i < count; i++) {
          event(other, 'weak', '2026-11-02T12:00:00.000');
        }
        sql.execute('COMMIT');
        final expected = <int, int>{
          for (final r in sql.select(
            'SELECT e.word_id,COUNT(*) AS n FROM words w JOIN word_memory_events e '
            'ON e.word_id=w.id WHERE w.wordbook_id=? AND e.created_at>=? '
            "AND e.created_at<? AND e.event_kind IN ('remembered','weak') "
            'GROUP BY e.word_id',
            [book, '2026-11-02T00:00:00.000', '2026-11-03T00:00:00.000'],
          ))
            r['word_id'] as int: r['n'] as int,
        };
        expect(expected, {word: 2});
        expect(database.learningTodayAnswerCounts(book, now), expected);
        expect(database.learningTodayAnswerCounts(-1, now), isEmpty);
        expect(
          database.learningTodayAnswerCounts(book, DateTime(2030)),
          isEmpty,
        );
      },
    );
  }

  test(
    'reopening adds date index without changing events or schema version',
    () async {
      final version = sql.select('PRAGMA user_version').single.values.single;
      sql.execute('DROP INDEX idx_word_memory_events_date_answer');
      database.dispose();
      database = AppDatabaseService(WordbookImportService());
      await database.init();
      expect(sql.select('PRAGMA user_version').single.values.single, version);
      expect(
        sql.select('SELECT COUNT(*) AS n FROM word_memory_events').single['n'],
        6,
      );
      expect(
        sql.select(
          'SELECT name FROM sqlite_master WHERE name='
          "'idx_word_memory_events_date_answer'",
        ),
        hasLength(1),
      );
      expect(database.learningTodayAnswerCounts(book, now), {word: 2});
    },
  );
}

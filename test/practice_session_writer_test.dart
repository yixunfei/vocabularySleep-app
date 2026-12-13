import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_writer.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory temp;
  late AppDatabaseService database;
  late Database sql;
  late String backup;
  late List<WordEntry> words;
  PracticeSessionWriter? writer;

  Future<PracticeSessionWriter> open({int capacity = 32}) async =>
      writer = await PracticeSessionWriter.open(
        path: database.dbPath,
        backupPath: backup,
        maxPending: capacity,
      );

  Future<void> start(List<int?> ids, {String id = 'session'}) =>
      writer!.startSession(sessionId: id, title: 'Practice', wordIds: ids);

  PracticeSessionSubmission answer(
    int index, {
    WordEntry? entry,
    String id = 'session',
    bool remembered = true,
    bool task = false,
    DateTime? time,
  }) => PracticeSessionSubmission(
    question: PracticeQuestionIdentity(sessionId: id, index: index),
    entry: entry ?? words.first,
    remembered: remembered,
    createdAt: time ?? DateTime(2026, 10, 30, 13),
    addToTask: task,
    weakReasonIds: remembered ? const [] : const ['meaning'],
  );

  test(
    'full 50000-word queue registers in order and rejects overflow atomically',
    () async {
      await open();
      final ids = List<int?>.generate(50000, (i) => words[i % words.length].id);
      await start(ids, id: 'full-queue');
      final stored = sql.select(
        'SELECT question_index,word_id FROM practice_session_queue WHERE session_id=? ORDER BY question_index',
        ['full-queue'],
      );
      expect(
        stored.map((row) => row['question_index']),
        List.generate(50000, (i) => i),
      );
      expect(stored.map((row) => row['word_id']), ids);
      await expectLater(
        start([...ids, ids.first], id: 'overflow'),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(
        sql.select(
          "SELECT * FROM practice_sessions WHERE session_id='overflow'",
        ),
        isEmpty,
      );
      expect(
        sql.select(
          "SELECT * FROM practice_session_queue WHERE session_id='overflow'",
        ),
        isEmpty,
      );
      expect(
        sql
            .select(
              "SELECT total,cursor FROM practice_sessions WHERE session_id='full-queue'",
            )
            .single['total'],
        50000,
      );
    },
  );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('practice-writer-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => temp.path);
    AppLogService.instance.resetForTest();
    database = AppDatabaseService(WordbookImportService());
    await database.init();
    await database.importWordbook(
      sourcePath: 'custom:writer',
      name: 'writer',
      entries: const [
        WordEntryPayload(word: 'alpha', fields: []),
        WordEntryPayload(word: 'beta', fields: []),
      ],
    );
    final book = database.getWordbooks().firstWhere(
      (book) => book.path == 'custom:writer',
    );
    words = database.getWords(book.id);
    database.setSetting('unrelated', 'preserved');
    backup = await database.createSafetyBackup(reason: 'practice_writer');
    sql = sqlite3.open(database.dbPath);
  });
  tearDown(() async {
    await writer?.close();
    writer = null;
    sql.dispose();
    database.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await temp.delete(recursive: true);
  });

  test(
    'ownership handoff normalizes daily counters without rewriting dashboard',
    () async {
      final original = jsonEncode({
        'date': ' 2026-10-31 ',
        'todayReviewed': 9.8,
        'todayRemembered': -2,
        'todaySessions': 3,
        'trackedEntries': words.map((w) => w.toJsonMap()).toList(),
        'customExtension': {'preserve': true},
      });
      database.setSetting('practiceDashboard', original);
      await open();
      expect(
        sql
            .select(
              'SELECT reviewed,remembered,sessions FROM practice_daily_totals',
            )
            .single
            .values
            .toList(),
        [9, 0, 3],
      );
      await writer!.release();
      final updated = jsonEncode({
        ...jsonDecode(original) as Map<String, dynamic>,
        'todayReviewed': 12,
        'todayRemembered': 8,
      });
      database.setSetting('practiceDashboard', updated);
      await writer!.acquire();
      expect(
        sql
            .select(
              'SELECT reviewed,remembered,sessions FROM practice_daily_totals',
            )
            .single
            .values
            .toList(),
        [12, 8, 3],
      );
      expect(database.getSetting('practiceDashboard'), updated);
    },
  );

  test(
    'task membership and acknowledgement roll back together then replay safely',
    () async {
      await open();
      await start([words.first.id, words.first.id]);
      final input = answer(0, remembered: false, task: true);
      await writer!.submit(input);
      final taskBook = database.getWordbooks().firstWhere(
        (b) => b.path == 'builtin:task',
      );
      sql.execute(
        "CREATE TRIGGER fail_task_ack BEFORE DELETE ON practice_task_outbox BEGIN SELECT RAISE(ABORT,'ack failure'); END",
      );
      await expectLater(
        writer!.consumeTaskOutbox(),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(database.getWords(taskBook.id), isEmpty);
      expect(sql.select('SELECT * FROM practice_task_outbox'), hasLength(1));
      sql.execute('DROP TRIGGER fail_task_ack');
      await writer!.close();
      await open();
      expect(await writer!.consumeTaskOutbox(), 1);
      expect(database.getWords(taskBook.id), hasLength(1));
      expect(sql.select('SELECT * FROM practice_task_outbox'), isEmpty);
      await writer!.close();
      await open();
      expect(await writer!.consumeTaskOutbox(), 0);
      await writer!.submit(input);
      await writer!.submit(answer(1, remembered: false, task: true));
      expect(
        await Future.wait([
          writer!.consumeTaskOutbox(),
          writer!.consumeTaskOutbox(),
        ]),
        [1, 0],
      );
      expect(database.getWords(taskBook.id), hasLength(1));
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(2));
      await writer!.release();
      database.deleteWordByEntryIdentity(taskBook.id, words.first);
      database.setSetting('taskWords', '[]');
      await writer!.acquire();
      await writer!.submit(input);
      expect(await writer!.consumeTaskOutbox(), 0);
      expect(database.getWords(taskBook.id), isEmpty);
    },
  );

  test(
    'task batch is bounded and handles temporary and deleted source words',
    () async {
      await open();
      await start([words.first.id]);
      await writer!.submit(answer(0, remembered: false, task: true));
      sql.execute('DELETE FROM words WHERE id=?', [words.first.id]);
      expect(await writer!.consumeTaskOutbox(), 1);
      final taskBook = database.getWordbooks().firstWhere(
        (b) => b.path == 'builtin:task',
      );
      expect(database.getWords(taskBook.id), isEmpty);
      const temporary = WordEntry(word: 'temporary', wordbookId: 0, fields: []);
      await start([null], id: 'temporary');
      await writer!.submit(
        answer(
          0,
          id: 'temporary',
          entry: temporary,
          remembered: false,
          task: true,
        ),
      );
      final raw = jsonEncode(temporary.toJsonMap());
      for (var i = 0; i < 65; i++) {
        sql.execute('INSERT INTO practice_task_outbox VALUES(?,?,?)', [
          'batch',
          i,
          raw,
        ]);
      }
      expect(await writer!.consumeTaskOutbox(), 64);
      expect(sql.select('SELECT * FROM practice_task_outbox'), hasLength(2));
      expect(await writer!.consumeTaskOutbox(), 2);
      expect(database.getWords(taskBook.id), hasLength(1));
      expect(await writer!.consumeTaskOutbox(), 0);
    },
  );

  test(
    'combined submission keeps failed task intents and releases the lease',
    () async {
      await open();
      await start([words.first.id]);
      await writer!.release();
      final input = answer(0, remembered: false, task: true);
      sql.execute(
        'CREATE TRIGGER fail_combined_task_ack BEFORE DELETE ON practice_task_outbox '
        "BEGIN SELECT RAISE(ABORT,'combined task ack failure'); END",
      );
      final (_, failure) = await writer!.submitWithLease(input);
      expect(failure?.$1, contains('combined task ack failure'));
      expect(
        sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      expect(sql.select('SELECT * FROM practice_task_outbox'), hasLength(1));
      expect(sql.select('SELECT * FROM practice_writer_lease'), isEmpty);

      sql.execute('DROP TRIGGER fail_combined_task_ack');
      final (_, retryFailure) = await writer!.submitWithLease(input);
      expect(retryFailure, isNull);
      final task = database.getWordbooks().singleWhere(
        (book) => book.path == 'builtin:task',
      );
      expect(database.getWords(task.id), hasLength(1));
      expect(sql.select('SELECT * FROM practice_task_outbox'), isEmpty);
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(1));
      expect(sql.select('SELECT * FROM practice_writer_lease'), isEmpty);
    },
  );

  test(
    'combined submission retries an answer after lease release fails',
    () async {
      await open();
      await start([words.first.id, words.first.id]);
      await writer!.release();
      final input = answer(0);
      sql.execute(
        'CREATE TRIGGER fail_combined_release BEFORE DELETE ON practice_writer_lease '
        "BEGIN SELECT RAISE(ABORT,'combined release failure'); END",
      );
      await expectLater(
        writer!.submitWithLease(input),
        throwsA(
          isA<PracticeWriterException>().having(
            (error) => error.message,
            'message',
            contains('combined release failure'),
          ),
        ),
      );
      expect(
        sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );

      sql.execute('DROP TRIGGER fail_combined_release');
      await writer!.submitWithLease(input);
      await expectLater(
        writer!.submitWithLease(answer(2)),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(sql.select('SELECT * FROM practice_writer_lease'), isEmpty);
      expect(
        sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(1));
    },
  );

  test(
    'worker commits actual projections and exact replay only once',
    () async {
      await open();
      await start([words.first.id]);
      final input = answer(0);
      final result = await writer!.submit(input);
      expect(result['replayed'], false);
      expect(result['cursor'], 1);
      expect((result['dashboard'] as Map)['totalSessions'], 1);
      expect((result['dashboard'] as Map)['history'], hasLength(1));
      final replay = await writer!.submit(input);
      expect(replay['replayed'], true);
      expect(sql.select('SELECT * FROM progress').single['times_played'], 1);
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(1));
      expect(database.getSetting('unrelated'), 'preserved');
      await expectLater(
        writer!.submit(answer(0, remembered: false)),
        throwsA(isA<PracticeWriterException>()),
      );
      await writer!.close();
      await open();
      expect((await writer!.submit(input))['replayed'], true);
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(1));
    },
  );

  test(
    'repeated word positions and different sessions use latest stored progress',
    () async {
      await open();
      await start([words.first.id, words.first.id]);
      await writer!.submit(answer(0, remembered: false, task: true));
      final second = await writer!.submit(answer(1));
      expect((second['dashboard'] as Map)['totalReviewed'], 2);
      expect(
        ((second['dashboard'] as Map)['history'] as List)
            .single['weakReasonCounts'],
        isEmpty,
      );
      expect(sql.select('SELECT * FROM practice_task_outbox'), hasLength(1));
      await start([words.first.id], id: 'second');
      await writer!.submit(answer(0, id: 'second'));
      expect(sql.select('SELECT * FROM progress').single['times_played'], 3);
      expect(
        sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(3),
      );
    },
  );

  test('transient entries count without word projections', () async {
    await open();
    await start([null]);
    final result = await writer!.submit(
      answer(
        0,
        entry: const WordEntry(wordbookId: 1, word: 'local'),
        remembered: false,
        task: true,
      ),
    );
    expect((result['dashboard'] as Map)['totalReviewed'], 1);
    expect(sql.select('SELECT * FROM progress'), isEmpty);
    expect(sql.select('SELECT * FROM word_memory_events'), isEmpty);
    expect(sql.select('SELECT * FROM practice_task_outbox'), hasLength(1));
  });

  test(
    'wrong position or content and changed session queue are rejected',
    () async {
      await open();
      await start([words.first.id]);
      await expectLater(
        writer!.submit(answer(1)),
        throwsA(isA<PracticeWriterException>()),
      );
      await expectLater(
        writer!.submit(answer(0, entry: words.last)),
        throwsA(isA<PracticeWriterException>()),
      );
      await expectLater(
        start([words.last.id]),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
      expect((await writer!.submit(answer(0)))['cursor'], 1);
    },
  );

  for (final failure in [
    'progress',
    'word_memory_events',
    'rememberedWords',
    'practiceDashboard',
    'practice_task_outbox',
    'practice_answer_receipts',
    'practice_sessions',
  ]) {
    test('worker rolls back $failure and retries original command', () async {
      await open();
      await start([words.first.id]);
      final settings = [
        'rememberedWords',
        'practiceDashboard',
      ].contains(failure);
      final table = settings ? 'settings' : failure;
      final operation = failure == 'practice_sessions' ? 'UPDATE' : 'INSERT';
      final where = settings ? "WHEN NEW.key='$failure'" : '';
      sql.execute(
        "CREATE TRIGGER fail_writer BEFORE $operation ON $table $where BEGIN SELECT RAISE(ABORT,'injected'); END",
      );
      final input = answer(0, remembered: false, task: true);
      await expectLater(
        writer!.submit(input),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(sql.select('SELECT * FROM progress'), isEmpty);
      expect(sql.select('SELECT * FROM word_memory_events'), isEmpty);
      expect(sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
      expect(sql.select('SELECT * FROM practice_task_outbox'), isEmpty);
      expect(
        sql.select('SELECT cursor FROM practice_sessions').single['cursor'],
        0,
      );
      expect(database.getSetting('practiceDashboard'), isNull);
      expect(
        sql
            .select('SELECT writing FROM practice_writer_lease')
            .single['writing'],
        0,
      );
      sql.execute('DROP TRIGGER fail_writer');
      await writer!.submit(input);
      expect(sql.select('SELECT * FROM practice_task_outbox'), hasLength(1));
    });
  }

  test('legacy projection writers are fenced until orderly release', () async {
    await open();
    expect(
      () => database.setSetting('practiceDashboard', '{}'),
      throwsA(isA<SqliteException>()),
    );
    expect(
      () => database.setSetting('rememberedWords', '[]'),
      throwsA(isA<SqliteException>()),
    );
    expect(
      () => database.setSetting('taskWords', '[]'),
      throwsA(isA<SqliteException>()),
    );
    database.setSetting('other', 'allowed');
    await writer!.close();
    database.setSetting('practiceDashboard', '{}');
    expect(database.getSetting('practiceDashboard'), '{}');
  });

  test(
    'bounded queue rejects overflow and close drains accepted requests',
    () async {
      await open(capacity: 2);
      await start([words.first.id, words.first.id]);
      final one = writer!.submit(answer(0));
      final two = writer!.submit(answer(1));
      await expectLater(writer!.submit(answer(1)), throwsStateError);
      final closed = writer!.close();
      await Future.wait([one, two]);
      await closed;
      expect(
        sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(2),
      );
      await expectLater(writer!.submit(answer(1)), throwsStateError);
      await writer!.close();
    },
  );

  test(
    'SQLite contention leaves the calling isolate responsive and retryable',
    () async {
      await open();
      await start([words.first.id]);
      sql.execute('BEGIN IMMEDIATE');
      final failed = expectLater(
        writer!.submit(answer(0)),
        throwsA(isA<PracticeWriterException>()),
      );
      var eventRan = false;
      await Future<void>.delayed(Duration.zero, () => eventRan = true);
      expect(eventRan, true);
      await failed;
      sql.execute('ROLLBACK');
      await writer!.submit(answer(0));
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(1));
    },
  );

  test(
    'captured local date and event instant survive deferred submission',
    () async {
      await open();
      await start([words.first.id]);
      final time = DateTime(2026, 10, 29, 23, 59);
      final result = await writer!.submit(answer(0, time: time));
      expect((result['dashboard'] as Map)['date'], '2026-10-29');
      final event = sql.select('SELECT * FROM word_memory_events').single;
      expect(
        DateTime.parse(event['created_at'] as String).toUtc(),
        time.toUtc(),
      );
    },
  );

  test('bad backup cannot initialize or fence the source database', () async {
    final corrupt = File('${temp.path}/corrupt.db')..writeAsStringSync('bad');
    await expectLater(
      PracticeSessionWriter.open(
        path: database.dbPath,
        backupPath: corrupt.path,
      ),
      throwsA(isA<PracticeWriterException>()),
    );
    database.setSetting('practiceDashboard', '{}');
    expect(
      sql.select(
        "SELECT name FROM sqlite_master WHERE name='practice_writer_lease'",
      ),
      isEmpty,
    );
  });

  test('submission freezes reasons and rejects excessive payloads', () {
    final reasons = ['meaning'];
    final command = PracticeSessionSubmission(
      question: const PracticeQuestionIdentity(sessionId: 'frozen', index: 0),
      entry: words.first,
      remembered: false,
      createdAt: DateTime(2026),
      weakReasonIds: reasons,
    );
    reasons.clear();
    expect((jsonDecode(command.payload) as Map)['weakReasonIds'], ['meaning']);
    expect(
      () => PracticeSessionSubmission(
        question: const PracticeQuestionIdentity(sessionId: 'large', index: 0),
        entry: WordEntry(wordbookId: 1, word: 'x' * 20000),
        remembered: true,
        createdAt: DateTime(2026),
      ),
      throwsArgumentError,
    );
  });

  test('another writer cannot acquire or release the active lease', () async {
    await open();
    await expectLater(
      PracticeSessionWriter.open(path: database.dbPath, backupPath: backup),
      throwsA(isA<PracticeWriterException>()),
    );
    expect(database.hasActivePracticeWriter, true);
    await start([words.first.id]);
    await writer!.submit(answer(0));
  });

  test('protected settings cannot be renamed out of the write fence', () async {
    database.setSetting('practiceDashboard', '{}');
    await open();
    expect(
      () => sql.execute(
        "UPDATE settings SET key='renamed' WHERE key='practiceDashboard'",
      ),
      throwsA(isA<SqliteException>()),
    );
    expect(
      () => sql.execute("DELETE FROM settings WHERE key='practiceDashboard'"),
      throwsA(isA<SqliteException>()),
    );
    await expectLater(database.restoreSafetyBackup(backup), throwsStateError);
    await expectLater(database.createSafetyBackup(), throwsStateError);
    expect(database.getSetting('practiceDashboard'), '{}');
  });

  test(
    'receipt survives actual word deletion after a writer handover',
    () async {
      await open();
      await start([words.first.id]);
      final input = answer(0);
      await writer!.submit(input);
      await writer!.close();
      sql.execute('PRAGMA foreign_keys=ON');
      sql.execute('DELETE FROM words WHERE id=?', [words.first.id]);
      backup = await database.createSafetyBackup(reason: 'after_delete');
      await open();
      expect((await writer!.submit(input))['replayed'], true);
      expect(
        sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      await start([words.first.id], id: 'deleted');
      await expectLater(
        writer!.submit(answer(0, id: 'deleted')),
        throwsA(isA<PracticeWriterException>()),
      );
    },
  );

  test(
    'future module schema fails closed without fencing legacy writes',
    () async {
      sql.execute(
        'CREATE TABLE practice_ledger_version(version INTEGER NOT NULL)',
      );
      sql.execute('INSERT INTO practice_ledger_version VALUES(999)');
      await expectLater(
        PracticeSessionWriter.open(path: database.dbPath, backupPath: backup),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(
        sql.select(
          "SELECT name FROM sqlite_master WHERE name='practice_writer_lease'",
        ),
        isEmpty,
      );
      database.setSetting('practiceDashboard', '{}');
    },
  );
  test('late previous-day submission does not rewind today counters', () async {
    await open();
    await start([words.first.id, words.first.id]);
    await writer!.submit(answer(0, time: DateTime(2026, 10, 29, 23, 58)));
    await start([words.last.id], id: 'today');
    await writer!.submit(
      answer(
        0,
        id: 'today',
        entry: words.last,
        time: DateTime(2026, 10, 30, 0, 1),
      ),
    );
    final late = await writer!.submit(
      answer(1, time: DateTime(2026, 10, 29, 23, 59)),
    );
    expect((late['dashboard'] as Map)['date'], '2026-10-30');
    expect((late['dashboard'] as Map)['todayReviewed'], 1);
    expect((late['dashboard'] as Map)['totalReviewed'], 3);
    expect(
      sql
          .select(
            "SELECT reviewed FROM practice_daily_totals WHERE date_key='2026-10-29'",
          )
          .single['reviewed'],
      2,
    );
  });

  test('nonpositive IDs remain transient queue identities', () async {
    await open();
    await start([0, -1]);
    await writer!.submit(
      answer(0, entry: const WordEntry(id: 0, wordbookId: 1, word: 'zero')),
    );
    final last = await writer!.submit(
      answer(
        1,
        entry: const WordEntry(id: -1, wordbookId: 1, word: 'negative'),
      ),
    );
    expect((last['dashboard'] as Map)['totalReviewed'], 2);
    expect(sql.select('SELECT * FROM progress'), isEmpty);
    expect(sql.select('SELECT * FROM word_memory_events'), isEmpty);
  });
  test(
    'failed COMMIT restores transaction depth and allows the same command retry',
    () async {
      await open();
      await start([words.first.id]);
      sql.execute('CREATE TABLE commit_parent(id INTEGER PRIMARY KEY)');
      sql.execute(
        'CREATE TABLE commit_child(id INTEGER REFERENCES commit_parent(id) DEFERRABLE INITIALLY DEFERRED)',
      );
      sql.execute(
        'CREATE TRIGGER defer_commit AFTER INSERT ON practice_answer_receipts BEGIN INSERT INTO commit_child VALUES(99); END',
      );
      final input = answer(0);
      await expectLater(
        writer!.submit(input),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
      expect(
        sql
            .select('SELECT writing FROM practice_writer_lease')
            .single['writing'],
        0,
      );
      sql.execute('DROP TRIGGER defer_commit');
      expect((await writer!.submit(input))['cursor'], 1);
    },
  );
}

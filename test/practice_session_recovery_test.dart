import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_writer.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  const view = PracticeSessionPreferences.defaults;
  late Directory temp;
  late AppDatabaseService database;
  late Database sql;
  late List<WordEntry> words;
  late String backup;
  PracticeSessionWriter? writer;
  Future<void> open() async {
    writer = await PracticeSessionWriter.open(
      path: database.dbPath,
      backupPath: backup,
    );
  }

  PracticeRecoveryContext context({
    List<WordEntry>? queue,
    String id = 'recovery',
  }) => PracticeRecoveryContext(
    sessionId: id,
    title: 'Original',
    subtitle: 'Scope',
    words: queue ?? words,
    shuffled: true,
    rotationKey: 'book:original',
    rotationSource: PracticeRoundSource.currentScope.name,
    rotationSourceCount: 19,
    rotationBatchSize: 3,
    rotationCursorAdvance: 3,
  );
  PracticeSessionSubmission answer(
    int i, {
    List<WordEntry>? queue,
    String id = 'recovery',
    bool remembered = false,
    bool withRecoveryView = true,
  }) => PracticeSessionSubmission(
    question: PracticeQuestionIdentity(sessionId: id, index: i),
    entry: (queue ?? words)[i],
    remembered: remembered,
    createdAt: DateTime(2026, 10, 31, 15),
    weakReasonIds: remembered ? [] : ['meaning'],
    addToWrongNotebook: !remembered,
    addToTask: !remembered,
    recoveryView: withRecoveryView ? view.toJsonMap() : null,
    questionType: 'flashcard',
  );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('practice-recovery-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => temp.path);
    AppLogService.instance.resetForTest();
    database = AppDatabaseService(WordbookImportService());
    await database.init();
    await database.importWordbook(
      sourcePath: 'custom:recovery',
      name: 'Recovery',
      entries: const [
        WordEntryPayload(word: 'alpha', fields: []),
        WordEntryPayload(word: 'beta', fields: []),
      ],
    );
    final book = database.getWordbooks().firstWhere(
      (b) => b.path == 'custom:recovery',
    );
    words = database.getWords(book.id);
    backup = await database.createSafetyBackup(reason: 'recovery_test');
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

  void trackRecoveryWrites() {
    sql.execute('CREATE TABLE recovery_write_audit(n INTEGER)');
    sql.execute(
      'CREATE TRIGGER track_recovery_update AFTER UPDATE ON practice_session_recovery '
      'BEGIN INSERT INTO recovery_write_audit VALUES(1); END',
    );
  }

  int recoveryWrites() =>
      sql.select('SELECT count(*) n FROM recovery_write_audit').single['n']
          as int;

  test(
    'recovery metadata updates once per new answer and never on replay',
    () async {
      await open();
      final mixed = {...view.toJsonMap(), 'defaultQuestionType': 'mixed'};
      await writer!.registerRecovery(context(), mixed);
      trackRecoveryWrites();
      final input = answer(0, remembered: true);
      await writer!.submit(input);
      expect(recoveryWrites(), 1);
      final recovered = await writer!.readRecovery('recovery');
      expect(recovered.status, 'active');
      expect(recovered.view['defaultQuestionType'], 'flashcard');
      await writer!.updateRecoveryView('recovery', 1, mixed);
      final beforeReplay = recoveryWrites();
      await writer!.submit(input);
      expect(recoveryWrites(), beforeReplay);
      expect(
        (await writer!.readRecovery('recovery')).view['defaultQuestionType'],
        'mixed',
      );
      await writer!.submit(answer(1, remembered: true));
      expect(recoveryWrites(), beforeReplay + 1);
      expect((await writer!.readRecovery('recovery')).status, 'completed');
      expect(
        sql.select('SELECT question_index FROM practice_answer_receipts'),
        hasLength(2),
      );
      expect(sql.select('SELECT id FROM word_memory_events'), hasLength(2));
    },
  );

  test(
    'recovery metadata failure rolls back view status receipt and projection',
    () async {
      await open();
      final mixed = {...view.toJsonMap(), 'defaultQuestionType': 'mixed'};
      await writer!.registerRecovery(context(), mixed);
      await writer!.setRecoveryStatus('recovery', 'paused');
      trackRecoveryWrites();
      final before = Map<String, Object?>.from(
        sql.select('SELECT * FROM practice_session_recovery').single,
      );
      sql.execute(
        "CREATE TRIGGER reject_event BEFORE INSERT ON word_memory_events BEGIN SELECT RAISE(ABORT,'injected'); END",
      );
      final input = answer(0, remembered: true);
      await expectLater(
        writer!.submit(input),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(
        Map<String, Object?>.from(
          sql.select('SELECT * FROM practice_session_recovery').single,
        ),
        before,
      );
      expect(
        sql.select('SELECT cursor FROM practice_sessions').single['cursor'],
        0,
      );
      expect(
        sql.select('SELECT question_index FROM practice_answer_receipts'),
        isEmpty,
      );
      expect(sql.select('SELECT id FROM word_memory_events'), isEmpty);
      expect(recoveryWrites(), 0);
      sql.execute('DROP TRIGGER reject_event');
      await writer!.submit(input);
      expect(recoveryWrites(), 1);
      expect(
        (await writer!.readRecovery('recovery')).view['defaultQuestionType'],
        'flashcard',
      );
    },
  );

  test(
    'recovery metadata without payload view preserves existing preferences',
    () async {
      await open();
      final mixed = {...view.toJsonMap(), 'defaultQuestionType': 'mixed'};
      await writer!.registerRecovery(context(), mixed);
      trackRecoveryWrites();
      await writer!.submit(
        answer(0, remembered: true, withRecoveryView: false),
      );
      expect(recoveryWrites(), 1);
      final recovered = await writer!.readRecovery('recovery');
      expect(recovered.view['defaultQuestionType'], 'mixed');
      expect(recovered.status, 'active');
    },
  );

  test('bounded full reads preserve child fields and exact IDs', () {
    final id = words.first.id!;
    sql.execute('UPDATE words SET entry_json=NULL, meaning=NULL WHERE id=?', [
      id,
    ]);
    sql.execute(
      'INSERT INTO word_fields '
      '(word_id,field_key,field_label,field_value_json,sort_order) '
      'VALUES (?,?,?,?,?)',
      [
        id,
        'examples',
        'Examples',
        jsonEncode(['first', 'second']),
        0,
      ],
    );
    final expected = database.hydrateWordEntry(words.first)!;
    expect(expected.fields.single.value, ['first', 'second']);
    final batch = database.getFullWordsByIds([words.last.id!, id, id, -1]);
    expect(batch.keys.toSet(), {id, words.last.id!});
    expect(batch[id]!.toJsonMap(), expected.toJsonMap());
    expect(database.getFullWordsByIds([]), isEmpty);
    expect(database.getFullWordsByIds(List.filled(100, id)).length, 1);
    expect(
      () => database.getFullWordsByIds(List.filled(101, id)),
      throwsArgumentError,
    );
  });

  test('mixed batch uses stored fields over incomplete inline content', () {
    final inlineId = words.first.id!;
    final childId = words.last.id!;
    sql.execute(
      'UPDATE words SET entry_json=?, extension_json=NULL WHERE id=?',
      [
        jsonEncode({
          'fields': [
            {'key': 'examples', 'label': 'Examples', 'value': r'\\\\n'},
          ],
        }),
        inlineId,
      ],
    );
    sql.execute(
      'UPDATE words SET entry_json=NULL, extension_json=NULL, '
      'meaning=NULL, primary_gloss=NULL WHERE id=?',
      [childId],
    );
    for (final id in [inlineId, childId]) {
      sql.execute(
        'INSERT INTO word_fields '
        '(word_id,field_key,field_label,field_value_json,sort_order) '
        'VALUES (?,?,?,?,?)',
        [
          id,
          'examples',
          'Examples',
          jsonEncode(['child only']),
          0,
        ],
      );
    }
    final inline = database.getFullWordsByIds([inlineId])[inlineId]!;
    final child = database.hydrateWordEntry(words.last)!;
    final batch = database.getFullWordsByIds([childId, inlineId]);
    expect(batch[inlineId]!.toJsonMap(), inline.toJsonMap());
    expect(batch[childId]!.toJsonMap(), child.toJsonMap());
    expect(batch[childId]!.fields.single.value, ['child only']);
    expect(batch[inlineId]!.fields.single.value, ['child only']);
    expect(
      batch[inlineId]!.copyWith(word: 'changed').toJsonMap(),
      inline.copyWith(word: 'changed').toJsonMap(),
    );
  });

  test('worker recovery preserves the exact hydrated nested content', () async {
    final source = jsonEncode({
      'escaped': r'\\\\\\\\n',
      'path': r'C:\\notes\\file',
    });
    sql.execute('UPDATE words SET source_payload_json=? WHERE id=?', [
      source,
      words.first.id,
    ]);
    final rich = WordEntry(
      id: words.first.id,
      wordbookId: words.first.wordbookId,
      word: words.first.word,
      fields: const [
        WordFieldItem(key: 'meaning', label: 'Meaning', value: 'first meaning'),
        WordFieldItem(
          key: 'examples',
          label: 'Examples',
          value: ['one example', 'second example'],
        ),
      ],
    );
    sql.execute('UPDATE words SET entry_json=? WHERE id=?', [
      jsonEncode(rich.toJsonMap()),
      words.first.id,
    ]);
    final expected = database.hydrateWordEntry(words.first)!;
    await open();
    await writer!.registerRecovery(
      context(queue: [expected]),
      view.toJsonMap(),
    );
    final recovered = await writer!.readRecovery('recovery');
    expect(recovered.words.single.toJsonMap(), expected.toJsonMap());
    expect(recovered.contentIndex!.meanings, [expected.displayMeaning.trim()]);
    expect(
      () => recovered.contentIndex!.meanings.clear(),
      throwsUnsupportedError,
    );
    expect(
      () => recovered.contentIndex!.meaningIndexes.clear(),
      throwsUnsupportedError,
    );
  });

  test(
    'initial full snapshot is readable before an answer without counters and is immutable',
    () async {
      await open();
      final original = context();
      await writer!.registerRecovery(original, view.toJsonMap());
      final restored = await writer!.readRecovery('recovery');
      expect(restored.recoveryContext.definition, original.definition);
      expect(
        identical(restored.recoveryContext, restored.recoveryContext),
        isTrue,
      );
      final external = restored.context;
      external['sessionId'] = 'mutated';
      (external['queue'] as List).clear();
      expect(restored.sessionId, 'recovery');
      expect(restored.context['queue'], hasLength(words.length));
      expect(restored.engineSnapshot.sessionId, 'recovery');
      expect(() => restored.view.clear(), throwsUnsupportedError);
      expect(() => restored.answers.clear(), throwsUnsupportedError);
      expect(restored.cursor, 0);
      expect(restored.status, 'active');
      expect(restored.context['rotationKey'], 'book:original');
      expect(restored.context['shuffled'], true);
      expect(restored.words.map((w) => w.id), words.map((w) => w.id));
      expect(database.getSetting('practiceDashboard'), isNull);
      expect(sql.select('SELECT * FROM word_memory_events'), isEmpty);
      expect(() => restored.words.clear(), throwsUnsupportedError);
      await writer!.registerRecovery(original, view.toJsonMap());
      expect(await writer!.listRecovery(), hasLength(1));
      await expectLater(
        writer!.registerRecovery(
          PracticeRecoveryContext(
            sessionId: 'recovery',
            title: 'Changed',
            words: words,
          ),
          view.toJsonMap(),
        ),
        throwsA(isA<PracticeWriterException>()),
      );
    },
  );

  test(
    'reopen resolves original repeated and temporary queue, quality choices and checkpoint',
    () async {
      const temporary = WordEntry(
        wordbookId: 0,
        word: 'temporary',
        meaning: 'local',
      );
      final queue = [words.first, words.first, temporary];
      await open();
      await writer!.registerRecovery(context(queue: queue), view.toJsonMap());
      final input = answer(0, queue: queue);
      await writer!.submit(input);
      await writer!.setRecoveryStatus('recovery', 'paused');
      await writer!.close();
      await open();
      final restored = await writer!.readRecovery('recovery');
      expect(restored.cursor, 1);
      expect(restored.status, 'paused');
      expect(restored.words.map((w) => w.id), [
        words.first.id,
        words.first.id,
        null,
      ]);
      expect(restored.answers.single.payload, input.payload);
      expect(restored.answers.single.quality, 1);
      expect(restored.answers.single.data['addToTask'], true);
      expect(restored.answers.single.data['addToWrongNotebook'], true);
      expect(restored.answers.single.weakReasonIds, ['meaning']);
      expect(restored.engineSnapshot.currentIndex, 1);
      expect(
        () => (restored.answers.single.data['weakReasonIds'] as List).clear(),
        throwsUnsupportedError,
      );
      await writer!.submit(input);
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(1));
      await writer!.submit(answer(1, queue: queue, remembered: true));
      await writer!.submit(answer(2, queue: queue));
      final done = await writer!.readRecovery('recovery');
      expect(done.status, 'completed');
      expect(done.cursor, 3);
      await writer!.setRecoveryStatus('recovery', 'paused');
      expect((await writer!.readRecovery('recovery')).status, 'completed');
      expect(
        (jsonDecode(database.getSetting('practiceDashboard')!)
            as Map)['history'],
        hasLength(1),
      );
      expect(sql.select('SELECT * FROM practice_task_outbox'), hasLength(2));
    },
  );

  test(
    'view update rejects stale cursor and receipt replay keeps its original view',
    () async {
      await open();
      await writer!.registerRecovery(context(), view.toJsonMap());
      final mixed = {...view.toJsonMap(), 'defaultQuestionType': 'mixed'};
      await writer!.updateRecoveryView('recovery', 0, mixed);
      expect(
        (await writer!.readRecovery('recovery')).view['defaultQuestionType'],
        'mixed',
      );
      final input = answer(0);
      await writer!.submit(input);
      await expectLater(
        writer!.updateRecoveryView('recovery', 0, mixed),
        throwsA(isA<PracticeWriterException>()),
      );
      await writer!.updateRecoveryView('recovery', 1, mixed);
      await writer!.submit(input);
      expect(
        (await writer!.readRecovery('recovery')).view['defaultQuestionType'],
        'mixed',
      );
    },
  );

  test(
    'abandon preserves receipts, events and pending outbox, refuses new answers',
    () async {
      await open();
      await writer!.registerRecovery(context(), view.toJsonMap());
      final input = answer(0);
      await writer!.submit(input);
      await writer!.setRecoveryStatus('recovery', 'abandoned');
      await writer!.setRecoveryStatus('recovery', 'active');
      final abandoned = await writer!.readRecovery('recovery');
      expect(abandoned.status, 'abandoned');
      expect(() => abandoned.engineSnapshot, throwsStateError);
      await writer!.submit(input);
      await expectLater(
        writer!.submit(answer(1)),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(1));
      expect(sql.select('SELECT * FROM practice_task_outbox'), hasLength(1));
      expect(
        sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
    },
  );

  test(
    'v1 migrates without inventing context or altering existing receipts',
    () async {
      await open();
      await writer!.startSession(
        sessionId: 'legacy',
        title: 'Legacy',
        wordIds: [words.first.id],
      );
      final input = PracticeSessionSubmission(
        question: const PracticeQuestionIdentity(sessionId: 'legacy', index: 0),
        entry: words.first,
        remembered: true,
        createdAt: DateTime(2026),
      );
      await writer!.submit(input);
      await writer!.close();
      sql.execute('DROP TABLE practice_session_recovery');
      sql.execute('UPDATE practice_ledger_version SET version=1');
      backup = await database.createSafetyBackup(reason: 'v1_snapshot');
      await open();
      expect(
        sql
            .select('SELECT version FROM practice_ledger_version')
            .single['version'],
        2,
      );
      final summaries = await writer!.listRecovery();
      expect(summaries.single['format_version'], isNull);
      await expectLater(
        writer!.readRecovery('legacy'),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(
        sql
            .select('SELECT payload FROM practice_answer_receipts')
            .single['payload'],
        input.payload,
      );
      await writer!.submit(input);
      expect(sql.select('SELECT * FROM word_memory_events'), hasLength(1));
    },
  );

  test(
    'failed v1 migration rolls back DDL/version and retry preserves original data',
    () async {
      await open();
      await writer!.close();
      sql.execute('DROP TABLE practice_session_recovery');
      sql.execute('UPDATE practice_ledger_version SET version=1');
      sql.execute(
        "CREATE TRIGGER fail_migration BEFORE UPDATE ON practice_ledger_version BEGIN SELECT RAISE(ABORT,'migration failure'); END",
      );
      await expectLater(open(), throwsA(isA<PracticeWriterException>()));
      expect(
        sql
            .select('SELECT version FROM practice_ledger_version')
            .single['version'],
        1,
      );
      expect(
        sql.select(
          "SELECT name FROM sqlite_master WHERE name='practice_session_recovery'",
        ),
        isEmpty,
      );
      sql.execute('DROP TRIGGER fail_migration');
      await open();
      expect(
        sql
            .select('SELECT version FROM practice_ledger_version')
            .single['version'],
        2,
      );
    },
  );

  for (final column in ['definition_json', 'view_json', 'format_version']) {
    test(
      'corrupt or future $column fails read without modifying original record',
      () async {
        await open();
        await writer!.registerRecovery(context(), view.toJsonMap());
        final Object value = column == 'format_version'
            ? 999
            : '{"format":999}';
        sql.execute('UPDATE practice_session_recovery SET $column=?', [value]);
        await expectLater(
          writer!.readRecovery('recovery'),
          throwsA(isA<PracticeWriterException>()),
        );
        expect(
          sql
              .select('SELECT $column FROM practice_session_recovery')
              .single[column],
          value,
        );
        expect(sql.select('SELECT * FROM practice_sessions'), hasLength(1));
        if (column == 'view_json') {
          sql.execute('UPDATE practice_session_recovery SET view_json=?', [
            jsonEncode(view.toJsonMap()),
          ]);
          final input = answer(0);
          await writer!.submit(input);
          final corruptReceipt = jsonDecode(input.payload) as Map;
          corruptReceipt['quality'] = 1.0;
          sql.execute('UPDATE practice_answer_receipts SET payload=?', [
            jsonEncode(corruptReceipt),
          ]);
          await expectLater(
            writer!.readRecovery('recovery'),
            throwsA(isA<PracticeWriterException>()),
          );
          expect(
            sql.select('SELECT * FROM practice_answer_receipts'),
            hasLength(1),
          );
        }
      },
    );
  }

  for (final change in ['delete', 'replace']) {
    test(
      'source $change never silently resolves a different identity',
      () async {
        await open();
        await writer!.registerRecovery(context(), view.toJsonMap());
        if (change == 'delete') {
          sql.execute('DELETE FROM words WHERE id=?', [words.first.id]);
        } else {
          sql.execute("UPDATE words SET entry_uid='replacement' WHERE id=?", [
            words.first.id,
          ]);
        }
        await expectLater(
          writer!.readRecovery('recovery'),
          throwsA(isA<PracticeWriterException>()),
        );
        expect(
          sql.select('SELECT * FROM practice_session_recovery'),
          hasLength(1),
        );
        await expectLater(
          writer!.submit(answer(0)),
          throwsA(isA<PracticeWriterException>()),
        );
        expect(sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
      },
    );
  }

  test(
    'initial registration rollback leaves no partial queue or session',
    () async {
      await open();
      sql.execute(
        "CREATE TRIGGER fail_definition BEFORE INSERT ON practice_session_recovery BEGIN SELECT RAISE(ABORT,'definition failure'); END",
      );
      await expectLater(
        writer!.registerRecovery(context(), view.toJsonMap()),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(sql.select('SELECT * FROM practice_sessions'), isEmpty);
      expect(sql.select('SELECT * FROM practice_session_queue'), isEmpty);
      sql.execute('DROP TRIGGER fail_definition');
      await writer!.registerRecovery(context(), view.toJsonMap());
      expect((await writer!.readRecovery('recovery')).cursor, 0);
    },
  );

  test(
    'list is bounded and invalid preference, queue and oversized temporary content are rejected',
    () async {
      await open();
      await writer!.registerRecovery(context(), view.toJsonMap());
      expect(await writer!.listRecovery(limit: 1), hasLength(1));
      expect(await writer!.listRecovery(limit: 1, offset: 1), isEmpty);
      await expectLater(
        writer!.listRecovery(limit: 51),
        throwsA(isA<PracticeWriterException>()),
      );
      await expectLater(
        writer!.updateRecoveryView('recovery', 0, {
          'defaultQuestionType': 'bad',
        }),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(() => context(queue: []), throwsFormatException);
      expect(
        () => context(queue: [WordEntry(wordbookId: 0, word: 'x' * 20000)]),
        throwsFormatException,
      );
    },
  );
}

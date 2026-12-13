import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_practice_content_snapshot_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_user_store_v2.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_writer.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'support/lexicon_package_fixture.dart';
import 'test_support/app_state_test_doubles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final view = PracticeSessionPreferences.defaults.toJsonMap();
  late Directory root;
  late AppDatabaseService app;
  late LexiconApplicationCatalogV2 catalog;
  late LexiconPackageFixture fixture;
  late LexiconPracticeContentSnapshotV2 snapshot;
  late WordEntry summary;
  late WordEntry pinnedWord;
  late String backup;
  PracticeSessionWriter? writer;
  String label(String key) => key;
  Future<void> openWriter() async {
    writer = await PracticeSessionWriter.open(
      path: app.dbPath,
      backupPath: backup,
    );
  }

  PracticeRecoveryContext context({
    String id = 'pinned-session',
    LexiconPracticeContentSnapshotV2? pin,
  }) => PracticeRecoveryContext.pinned(
    sessionId: id,
    title: 'Pinned practice',
    contentSnapshot: pin ?? snapshot,
    shuffled: true,
    rotationSource: PracticeRoundSource.currentScope.name,
    rotationKey: 'rotation-key',
    rotationSourceCount: 3,
    rotationBatchSize: 3,
    rotationCursorAdvance: 3,
    subtitle: 'Original scope',
  );
  PracticeSessionSubmission answer(
    int index, {
    WordEntry? word,
    String id = 'pinned-session',
    String? snapshotId,
    bool omitPin = false,
    bool addToTask = false,
    bool remembered = true,
  }) => PracticeSessionSubmission(
    question: PracticeQuestionIdentity(sessionId: id, index: index),
    entry: word ?? pinnedWord,
    remembered: remembered,
    createdAt: DateTime(2026, 11, 12, 18),
    addToTask: addToTask,
    addToWrongNotebook: false,
    recoveryView: view,
    questionType: 'flashcard',
    contentSnapshotId: omitPin ? null : snapshotId ?? snapshot.id,
  );
  void edit(String lemma, int version) =>
      LexiconUserStoreV2(app.isolatedConnection).saveOverlay(
        studyId: summary.entryUid!,
        base: LexiconEntryV2.fromJson(fixture.entries.single),
        operations: [
          LexiconOverlayOp.set(['lemma'], lemma),
        ],
        expectedVersion: version,
        eventId: 'lemma-$version',
      );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lexicon-practice-recovery-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => root.path);
    AppLogService.instance.resetForTest();
    app = await AppDatabaseService.createIsolated(
      p.join(root.path, 'app.sqlite'),
    );
    catalog = await LexiconApplicationCatalogV2.open(
      app,
      p.join(root.path, 'content'),
    );
    fixture = await LexiconPackageFixture.create(p.join(root.path, 'source'));
    final book = await catalog.installNewBook(
      fixture.root.path,
      name: 'Fixture',
      glossLanguage: 'zh',
    );
    summary = app.getWords(book).single;
    edit('pinned presentation', 0);
    snapshot = await catalog.capturePracticeContent(
      wordbookId: book,
      orderedIds: List.filled(3, summary.id!),
    );
    pinnedWord = (await catalog.readPracticeContent(
      snapshot.id,
      fieldLabel: label,
      limit: 1,
    )).single.word;
    backup = await app.createSafetyBackup(reason: 'pinned_recovery_test');
    await openWriter();
  });
  tearDown(() async {
    await writer?.close();
    writer = null;
    await catalog.close();
    app.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  test(
    'pinned task outbox commits references and replay preserves manual removal',
    () async {
      final task = app.getSpecialWordbook('task')!.id;
      final db = app.isolatedConnection;
      await writer!.registerRecovery(context(), view);
      final input = answer(0, addToTask: true, remembered: false);
      await writer!.submit(input);
      expect(db.select('SELECT * FROM practice_task_outbox'), hasLength(1));
      expect(await writer!.consumeTaskOutbox(), 1);
      expect(app.getWords(task).single.id, pinnedWord.id);
      expect(app.getWords(task).single.wordbookId, pinnedWord.wordbookId);
      expect(db.select('SELECT * FROM words'), hasLength(1));
      expect(app.getSpecialWordbook('task')!.wordCount, 1);
      expect(app.learningTodayAnswerCounts(task, DateTime(2026, 11, 12)), {
        pinnedWord.id!: 1,
      });
      expect(jsonDecode(app.getSetting('taskWords')!), [
        pinnedWord.collectionReferenceKey,
      ]);
      await writer!.release();
      app.deleteWordByEntryIdentity(task, pinnedWord);
      app.setSetting('taskWords', '[]');
      await writer!.acquire();
      await writer!.submit(input);
      expect(await writer!.consumeTaskOutbox(), 0);
      expect(app.getWords(task), isEmpty);
      expect(db.select('SELECT * FROM word_memory_events'), hasLength(1));
      expect(db.select('SELECT * FROM words'), hasLength(1));
    },
  );

  test(
    'task acknowledgement and settings failure roll back all membership writes',
    () async {
      final task = app.getSpecialWordbook('task')!.id;
      final db = app.isolatedConnection;
      await writer!.registerRecovery(context(), view);
      await writer!.submit(answer(0, addToTask: true, remembered: false));
      final original =
          db
                  .select('SELECT entry_json FROM practice_task_outbox')
                  .single['entry_json']
              as String;
      final broken = jsonDecode(original) as Map;
      broken['contentReference']['study_id'] = 'wrong-study';
      db.execute('UPDATE practice_task_outbox SET entry_json=?', [
        jsonEncode(broken),
      ]);
      await expectLater(
        writer!.consumeTaskOutbox(),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(app.getWords(task), isEmpty);
      expect(db.select('SELECT * FROM practice_task_outbox'), hasLength(1));
      db.execute('UPDATE practice_task_outbox SET entry_json=?', [original]);
      db.execute(
        "CREATE TRIGGER fail_task_settings BEFORE INSERT ON settings WHEN NEW.key='taskWords' BEGIN SELECT RAISE(ABORT,'injected task settings failure'); END",
      );
      await expectLater(
        writer!.consumeTaskOutbox(),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(app.getWords(task), isEmpty);
      expect(app.getSpecialWordbook('task')!.wordCount, 0);
      expect(db.select('SELECT * FROM practice_task_outbox'), hasLength(1));
      db.execute('DROP TRIGGER fail_task_settings');
      await writer!.close();
      writer = null;
      await openWriter();
      expect(await writer!.consumeTaskOutbox(), 1);
      expect(app.getWords(task).single.id, pinnedWord.id);
      expect(db.select('SELECT * FROM practice_task_outbox'), isEmpty);
    },
  );

  test(
    'collection-scope recovery validates the original source book',
    () async {
      final task = app.getSpecialWordbook('task')!.id;
      app.upsertWord(task, pinnedWord.toPayload());
      final pin = await catalog.capturePracticeContent(
        wordbookId: task,
        orderedIds: [pinnedWord.id!],
      );
      final word = (await catalog.readPracticeContent(
        pin.id,
        fieldLabel: label,
      )).single.word;
      final recovery = context(pin: pin);
      await writer!.registerRecovery(recovery, view);
      app.clearWordbook(task);
      await expectLater(
        writer!.submit(
          answer(
            0,
            word: word.copyWith(wordbookId: task),
            snapshotId: pin.id,
          ),
        ),
        throwsA(isA<PracticeWriterException>()),
      );
      await writer!.submit(
        answer(
          0,
          word: word,
          snapshotId: pin.id,
          remembered: false,
          addToTask: true,
        ),
      );
      expect(await writer!.consumeTaskOutbox(), 1);
      final checkpoint = await writer!.readPinnedRecovery(recovery.sessionId);
      expect(checkpoint.contentSnapshot.wordbookId, task);
      expect(checkpoint.cursor, 1);
      expect(app.getWords(task).single.wordbookId, summary.wordbookId);
    },
  );

  test('format3 is compact and strict without a materialized queue', () {
    final compact = context(
      pin: LexiconPracticeContentSnapshotV2(
        snapshot.id,
        snapshot.wordbookId,
        50000,
      ),
    );
    final data = jsonDecode(compact.definition) as Map;
    expect(compact.definition.length, lessThan(1024));
    expect(data.containsKey('queue'), false);
    expect(compact.contentSnapshot!.length, 50000);
    expect(
      PracticeRecoveryContext.fromDefinition(compact.definition).rotationKey,
      'rotation-key',
    );
    expect(
      () => PracticeRecoveryContext.fromDefinition(
        jsonEncode({...data, 'queue': []}),
      ),
      throwsFormatException,
    );
    expect(
      () => PracticeRecoveryContext.fromDefinition(
        jsonEncode({
          ...data,
          'wordbookIds': [999],
        }),
      ),
      throwsFormatException,
    );
    expect(
      () =>
          context(pin: const LexiconPracticeContentSnapshotV2('invalid', 1, 1)),
      throwsFormatException,
    );
    expect(
      () =>
          context(pin: LexiconPracticeContentSnapshotV2(snapshot.id, 1, 50001)),
      throwsFormatException,
    );
  });

  test(
    'AppState registers, commits and reads the pinned checkpoint without legacy recovery',
    () async {
      await writer!.close();
      writer = null;
      final settings = SettingsService(app);
      final state = AppState(
        database: app,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(app, settings: settings),
      );
      try {
        final recovery = context();
        await state.preparePracticeRecovery(recovery, view);
        final input = answer(0);
        for (var i = 0; i < 2; i++) {
          await state.commitPracticeSessionAnswer(
            submission: input,
            title: recovery.title,
            words: List.filled(3, pinnedWord),
            recoveryContext: recovery,
          );
        }
        final checkpoint = await state.readPinnedPracticeRecovery(
          recovery.sessionId,
        );
        expect(checkpoint.cursor, 1);
        expect(
          (await state.readPinnedPracticeAnswers(checkpoint)).single.wordId,
          pinnedWord.id,
        );
        expect(
          app.isolatedConnection.select('SELECT * FROM word_memory_events'),
          hasLength(1),
        );
        expect(
          app.isolatedConnection.select(
            'SELECT * FROM practice_answer_receipts',
          ),
          hasLength(1),
        );
      } finally {
        await state.closePracticePersistence();
        state.dispose();
      }
    },
  );

  test(
    '50k reference queue registers and validates without full word payloads',
    () async {
      final large = await catalog.capturePracticeContent(
        wordbookId: snapshot.wordbookId,
        orderedIds: List.filled(50000, summary.id!),
      );
      final recovery = context(pin: large);
      await writer!.registerRecovery(recovery, view);
      final checkpoint = await writer!.readPinnedRecovery(recovery.sessionId);
      expect(checkpoint.contentSnapshot.length, 50000);
      expect(checkpoint.context.definition.length, lessThan(1024));
      expect(
        app.isolatedConnection
            .select('SELECT count(*) AS n FROM practice_session_queue')
            .single['n'],
        50000,
      );
      expect(await writer!.readPinnedRecoveryAnswers(checkpoint), isEmpty);
    },
  );

  test(
    'writer registers pinned queue, submits repeated identities and reopens historical content',
    () async {
      final original = context();
      await writer!.registerRecovery(original, view);
      await writer!.registerRecovery(original, view);
      edit('newer presentation', 1);
      final input = answer(0);
      await writer!.submit(input);
      await writer!.submit(input);
      await writer!.close();
      await openWriter();
      final checkpoint = await writer!.readPinnedRecovery(original.sessionId);
      expect(checkpoint.cursor, 1);
      expect(checkpoint.remembered, 1);
      expect(checkpoint.context.definition, original.definition);
      expect(checkpoint.context.contentSnapshot!.id, snapshot.id);
      final receipts = await writer!.readPinnedRecoveryAnswers(
        checkpoint,
        limit: 1,
      );
      expect(receipts.single.wordId, summary.id);
      expect(
        (receipts.single.data['entry'] as Map)['word'],
        'pinned presentation',
      );
      expect(receipts.single.data['contentSnapshotId'], snapshot.id);
      final content = await catalog.readPracticeContent(
        checkpoint.contentSnapshot.id,
        fieldLabel: label,
      );
      expect(
        content.map((p) => p.word.word),
        everyElement('pinned presentation'),
      );
      expect(
        (await catalog.hydrate(summary, fieldLabel: label))!.word,
        'newer presentation',
      );
      await writer!.submit(answer(1));
      await writer!.submit(answer(2));
      final complete = await writer!.readPinnedRecovery(original.sessionId);
      expect(complete.status, 'completed');
      expect(
        (await writer!.readPinnedRecoveryAnswers(complete)).map((a) => a.index),
        [0, 1, 2],
      );
      expect(
        (await writer!.listRecovery()).single['recoverability'],
        'pinned_content',
      );
      await expectLater(
        writer!.readRecovery(original.sessionId),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(
        app.isolatedConnection
            .select('SELECT * FROM practice_answer_receipts')
            .length,
        3,
      );
      expect(
        app.isolatedConnection.select('PRAGMA foreign_key_check'),
        isEmpty,
      );
    },
  );

  test(
    'wrong snapshot scope and binding failure roll back all session rows',
    () async {
      for (final pin in [
        LexiconPracticeContentSnapshotV2(
          snapshot.id,
          snapshot.wordbookId + 1,
          3,
        ),
        LexiconPracticeContentSnapshotV2(snapshot.id, snapshot.wordbookId, 2),
        LexiconPracticeContentSnapshotV2(
          '00000000-0000-4000-8000-000000000000',
          snapshot.wordbookId,
          3,
        ),
      ]) {
        await expectLater(
          writer!.registerRecovery(context(pin: pin), view),
          throwsA(isA<PracticeWriterException>()),
        );
      }
      final db = app.isolatedConnection;
      db.execute(
        "CREATE TRIGGER fail_pin BEFORE INSERT ON v2_practice_session_content BEGIN SELECT RAISE(ABORT,'injected'); END",
      );
      await expectLater(
        writer!.registerRecovery(context(), view),
        throwsA(isA<PracticeWriterException>()),
      );
      for (final table in [
        'practice_sessions',
        'practice_session_queue',
        'practice_session_recovery',
        'v2_practice_session_content',
      ]) {
        expect(db.select('SELECT * FROM $table'), isEmpty);
      }
      db.execute('DROP TRIGGER fail_pin');
      await writer!.registerRecovery(context(), view);
      final other = await catalog.capturePracticeContent(
        wordbookId: snapshot.wordbookId,
        orderedIds: List.filled(3, summary.id!),
      );
      await expectLater(
        writer!.registerRecovery(context(pin: other), view),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(
        (await writer!.readPinnedRecovery('pinned-session')).contentSnapshot.id,
        snapshot.id,
      );
    },
  );

  test(
    'only the pinned identity and revision may advance the answer ledger',
    () async {
      await writer!.registerRecovery(context(), view);
      edit('latest', 1);
      final latest = await catalog.hydrate(summary, fieldLabel: label);
      for (final rejected in [
        answer(0, omitPin: true),
        answer(0, snapshotId: 'different'),
        answer(0, word: latest),
        answer(0, word: pinnedWord.copyWith(entryUid: 'wrong-study')),
      ]) {
        await expectLater(
          writer!.submit(rejected),
          throwsA(isA<PracticeWriterException>()),
        );
      }
      expect((await writer!.readPinnedRecovery('pinned-session')).cursor, 0);
      expect(
        app.isolatedConnection.select('SELECT * FROM practice_answer_receipts'),
        isEmpty,
      );
      expect(
        app.isolatedConnection.select('SELECT * FROM practice_task_outbox'),
        isEmpty,
      );
      await writer!.submit(answer(0));
      expect((await writer!.readPinnedRecovery('pinned-session')).cursor, 1);
    },
  );

  test(
    'receipt pagination checks bounds, cursor races and historical reference corruption',
    () async {
      await writer!.registerRecovery(context(), view);
      final stale = await writer!.readPinnedRecovery('pinned-session');
      await writer!.submit(answer(0));
      await expectLater(
        writer!.readPinnedRecoveryAnswers(stale),
        throwsA(isA<PracticeWriterException>()),
      );
      final current = await writer!.readPinnedRecovery('pinned-session');
      for (final limit in [0, 61]) {
        await expectLater(
          writer!.readPinnedRecoveryAnswers(current, limit: limit),
          throwsA(isA<PracticeWriterException>()),
        );
      }
      expect(
        await writer!.readPinnedRecoveryAnswers(current, offset: 1),
        isEmpty,
      );
      final db = app.isolatedConnection;
      final payload =
          jsonDecode(
                db
                        .select('SELECT payload FROM practice_answer_receipts')
                        .single['payload']
                    as String,
              )
              as Map;
      (payload['contentReference'] as Map)['revision'] = '0' * 64;
      db.execute('UPDATE practice_answer_receipts SET payload=?', [
        jsonEncode(payload),
      ]);
      await expectLater(
        writer!.readPinnedRecoveryAnswers(current),
        throwsA(isA<PracticeWriterException>()),
      );
    },
  );

  test(
    'recovery detects ledger queue corruption and oversize receipt before transfer',
    () async {
      await writer!.registerRecovery(context(), view);
      final db = app.isolatedConnection;
      db.execute('UPDATE practice_session_recovery SET definition_json=?', [
        'x' * 17000,
      ]);
      await expectLater(
        writer!.readPinnedRecovery('pinned-session'),
        throwsA(isA<PracticeWriterException>()),
      );
      db.execute('UPDATE practice_session_recovery SET definition_json=?', [
        context().definition,
      ]);
      db.execute("UPDATE practice_sessions SET queue_json='[0,0,0]'");
      await expectLater(
        writer!.readPinnedRecovery('pinned-session'),
        throwsA(isA<PracticeWriterException>()),
      );
      db.execute('UPDATE practice_sessions SET queue_json=?', [
        jsonEncode(List.filled(3, summary.id)),
      ]);
      await writer!.submit(answer(0));
      final checkpoint = await writer!.readPinnedRecovery('pinned-session');
      final payload =
          jsonDecode(
                db
                        .select('SELECT payload FROM practice_answer_receipts')
                        .single['payload']
                    as String,
              )
              as Map;
      payload['unexpected'] = 'x' * 17000;
      db.execute('UPDATE practice_answer_receipts SET payload=?', [
        jsonEncode(payload),
      ]);
      await expectLater(
        writer!.readPinnedRecoveryAnswers(checkpoint),
        throwsA(isA<PracticeWriterException>()),
      );
      await expectLater(
        writer!.readPinnedRecovery('pinned-session'),
        throwsA(isA<PracticeWriterException>()),
      );
    },
  );

  test(
    'format3 is refused without isolation marker while format2 still works',
    () async {
      app.isolatedConnection.execute('DROP TABLE lexicon_isolation_meta');
      await expectLater(
        writer!.registerRecovery(context(), view),
        throwsA(isA<PracticeWriterException>()),
      );
      final legacy = PracticeRecoveryContext(
        sessionId: 'legacy',
        title: 'Legacy',
        words: [summary],
      );
      await writer!.registerRecovery(legacy, view);
      expect(
        (await writer!.readRecovery('legacy')).words.single.id,
        summary.id,
      );
      await expectLater(
        writer!.submit(answer(0, id: 'legacy')),
        throwsA(isA<PracticeWriterException>()),
      );
    },
  );
}

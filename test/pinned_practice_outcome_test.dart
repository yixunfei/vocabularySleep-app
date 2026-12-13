import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/pinned_practice_outcome.dart';
import 'package:vocabulary_sleep_app/src/models/practice_pinned_recovery_checkpoint.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/repositories/native_practice_session_ledger.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_writer_ownership.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_user_store_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_writer.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_round_outcome.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'support/lexicon_package_fixture.dart';
import 'test_support/app_state_test_doubles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final view = PracticeSessionPreferences.defaults.toJsonMap();
  final qualities = [
    AnswerQuality.again,
    AnswerQuality.good,
    AnswerQuality.hard,
    AnswerQuality.easy,
    AnswerQuality.again,
  ];
  final objectives = <bool?>[false, true, null, true, false];
  final reasons = [
    ['old'],
    <String>[],
    ['hard'],
    <String>[],
    ['meaning', 'meaning', 'spelling'],
  ];
  late Directory root;
  late AppDatabaseService app;
  late LexiconApplicationCatalogV2 catalog;
  late LexiconPackageFixture first;
  late List<WordEntry> sources, words;
  late PracticeRecoveryContext recovery;
  late String backup;
  PracticeSessionWriter? writer;
  String label(String key) => key;
  void edit(String lemma, int version) =>
      LexiconUserStoreV2(app.isolatedConnection).saveOverlay(
        studyId: sources.first.entryUid!,
        base: LexiconEntryV2.fromJson(first.entries.single),
        operations: [
          LexiconOverlayOp.set(['lemma'], lemma),
        ],
        expectedVersion: version,
        eventId: 'edit-$version',
      );
  PracticeSessionSubmission submission(int index) => PracticeSessionSubmission(
    question: PracticeQuestionIdentity(
      sessionId: recovery.sessionId,
      index: index,
    ),
    entry: words[index],
    remembered: qualities[index].isRemembered,
    quality: qualities[index],
    objectiveCorrect: objectives[index],
    questionType: objectives[index] == null ? 'flashcard' : 'meaning_choice',
    weakReasonIds: reasons[index],
    createdAt: DateTime(2026, 11, 12),
    recoveryView: view,
    contentSnapshotId: recovery.contentSnapshot!.id,
  );
  Future<PracticePinnedRecoveryCheckpoint> finish() async {
    for (var i = 0; i < 5; i++) {
      await writer!.submit(submission(i));
    }
    return writer!.readPinnedRecovery(recovery.sessionId);
  }

  List<int?> ids(Iterable<WordEntry> entries) =>
      entries.map((word) => word.id).toList();

  setUp(() async {
    root = await Directory.systemTemp.createTemp('pinned-outcome-');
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
    sources = [];
    for (var index = 0; index < 2; index++) {
      final fixture = await LexiconPackageFixture.create(
        p.join(root.path, 'source$index'),
      );
      if (index == 0) first = fixture;
      final bookId = index == 0
          ? LexiconPackageFixture.bookId
          : '55555555-5555-4555-8555-555555555555';
      fixture.manifest['book']['book_id'] = bookId;
      fixture.items.single['book_id'] = bookId;
      if (index == 0) {
        fixture.items.add({
          ...fixture.items.single,
          'item_id': '44444444-4444-4444-8444-444444444444',
          'ordinal': 2,
        });
      }
      final db = sqlite3.open(p.join(fixture.root.path, 'content.sqlite'));
      db.execute('DELETE FROM book_items');
      db.execute('UPDATE books SET book_id=?,detail=?', [
        bookId,
        jsonEncode(fixture.manifest['book']),
      ]);
      for (final item in fixture.items) {
        db.execute('INSERT INTO book_items VALUES (?,?,?,?,?)', [
          item['item_id'],
          item['book_id'],
          item['entry_id'],
          item['ordinal'],
          jsonEncode(item['source_ref']),
        ]);
      }
      db.dispose();
      fixture.manifest['items'] = fixture.items.length;
      await fixture.writeShard('items', fixture.items);
      await fixture.resignDatabase();
      final book = await catalog.installNewBook(
        fixture.root.path,
        name: 'Book $index',
        glossLanguage: 'zh',
      );
      sources.addAll(app.getWordsLite(book));
    }
    edit('pinned A', 0);
    final task = app.getSpecialWordbook('task')!.id;
    for (final word in sources) {
      app.upsertWord(task, word.toPayload());
    }
    final pin = await catalog.capturePracticeContent(
      wordbookId: task,
      orderedIds: [
        sources[0].id!,
        sources[1].id!,
        sources[0].id!,
        sources[2].id!,
        sources[1].id!,
      ],
    );
    words = (await catalog.readPracticeContent(
      pin.id,
      fieldLabel: label,
    )).map((projection) => projection.word).toList();
    recovery = PracticeRecoveryContext.pinned(
      sessionId: 'outcome-session',
      title: 'Outcome',
      shuffled: false,
      contentSnapshot: pin,
    );
    backup = await app.createSafetyBackup(reason: 'outcome-test');
    writer = await PracticeSessionWriter.open(
      path: app.dbPath,
      backupPath: backup,
    );
    await writer!.registerRecovery(recovery, view);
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
    'reading forks only the selected confirmed frozen positions in order',
    () async {
      for (var index = 0; index < 4; index++) {
        await writer!.submit(submission(index));
      }
      final checkpoint = await writer!.readPinnedRecovery(recovery.sessionId);
      final positions = await writer!.readPinnedOutcomePositions(
        checkpoint,
        PinnedPracticeSubset.all,
        confirmedUnique: true,
      );
      expect(positions, [2, 1, 3]);
      final before = app.isolatedConnection
          .select('SELECT 1 FROM practice_answer_receipts')
          .length;
      const request = 'a9faa537-210a-4b9c-9af6-733621dbdf99';
      final fork = await writer!.forkPinnedReading(checkpoint, [3, 2], request);
      expect(fork.length, 2);
      expect(
        (await writer!.forkPinnedReading(checkpoint, [3, 2], request)).id,
        fork.id,
      );
      await expectLater(
        writer!.forkPinnedReading(checkpoint, [4], request),
        throwsA(anything),
      );
      final entries = await catalog.readPracticeContent(
        fork.id,
        fieldLabel: label,
      );
      expect(ids(entries.map((entry) => entry.word)), [
        words[3].id,
        words[2].id,
      ]);
      expect(
        app.isolatedConnection
            .select('SELECT 1 FROM practice_answer_receipts')
            .length,
        before,
      );
    },
  );

  test(
    'paged outcome matches latest-answer semantics across books and duplicate positions',
    () async {
      final checkpoint = await finish();
      final result = await writer!.readPinnedOutcome(checkpoint);
      final legacy = PracticeRoundOutcome(
        PracticeSessionSnapshot(
          sessionId: recovery.sessionId,
          words: words,
          currentIndex: 5,
          answers: [
            for (var i = 0; i < 5; i++)
              PracticeAnswerRecord(
                questionIndex: i,
                wordId: words[i].id,
                remembered: qualities[i].isRemembered,
                quality: qualities[i],
                objectiveCorrect: objectives[i],
                weakReasonIds: reasons[i],
              ),
          ],
          status: PracticeSessionStatus.completed,
        ),
      );
      expect(result.attempts, legacy.attempts);
      expect(result.uniqueCount, legacy.uniqueCount);
      expect(result.rememberedCount, legacy.remembered.length);
      expect(result.reinforceCount, legacy.reinforce.length);
      expect(result.reasonCounts, legacy.reasonCounts);
      expect(result.reasonCounts, {'meaning': 1, 'spelling': 1});
      expect(result.qualityCounts, {
        'again': 2,
        'hard': 1,
        'good': 1,
        'easy': 1,
      });
      expect(result.objectiveAnswered, 4);
      expect(result.objectiveCorrect, 2);
      expect(
        await writer!.readPinnedOutcomePositions(
          checkpoint,
          PinnedPracticeSubset.remembered,
        ),
        [2, 3],
      );
      expect(
        await writer!.readPinnedOutcomePositions(
          checkpoint,
          PinnedPracticeSubset.reinforce,
        ),
        [2, 4],
      );
      expect(
        await writer!.readPinnedOutcomePositions(
          checkpoint,
          PinnedPracticeSubset.all,
          offset: 1,
          limit: 2,
        ),
        [1, 2],
      );
      final selected = await catalog.readPracticeContentPositions(
        checkpoint.contentSnapshot.id,
        [3, 2, 3],
        fieldLabel: label,
      );
      expect(ids(selected.map((p) => p.word)), [
        sources[2].id,
        sources[0].id,
        sources[2].id,
      ]);
      expect(selected[0].word.wordbookId, isNot(selected[1].word.wordbookId));
      await expectLater(
        writer!.readPinnedOutcomePositions(
          checkpoint,
          PinnedPracticeSubset.all,
          limit: 61,
        ),
        throwsA(isA<PracticeWriterException>()),
      );
      await expectLater(
        catalog.readPracticeContentPositions(checkpoint.contentSnapshot.id, [
          5,
        ], fieldLabel: label),
        throwsArgumentError,
      );
    },
  );

  test(
    'reading replay rolls back the fork if launch fails and retries exactly once',
    () async {
      final checkpoint = await finish();
      final db = app.isolatedConnection;
      const request = 'd6ff4925-ea7e-42d6-a7de-ff38584bf10d';
      const title = 'Replay reading';
      final snapshots = db.select(
        'SELECT * FROM v2_practice_content_snapshots',
      );
      final sessions = db.select('SELECT * FROM practice_sessions');
      final receipts = db.select('SELECT * FROM practice_answer_receipts');
      final events = db.select('SELECT * FROM word_memory_events');
      db.execute('''
      CREATE TRIGGER reject_reading_launch BEFORE INSERT ON v2_practice_launches
      WHEN NEW.session_id='$request'
      BEGIN SELECT RAISE(ABORT,'injected launch failure'); END;
    ''');
      await expectLater(
        writer!.launchPinnedReading(checkpoint, [3, 2], title, request),
        throwsA(
          isA<PracticeWriterException>().having(
            (error) => error.toString(),
            'error',
            contains('injected launch failure'),
          ),
        ),
      );
      expect(
        db.select('SELECT * FROM v2_practice_content_snapshots'),
        snapshots,
      );
      expect(db.select('SELECT * FROM practice_sessions'), sessions);
      expect(
        db.select(
          "SELECT 1 FROM sqlite_schema WHERE name='study_reading_practice_fork_v1'",
        ),
        isEmpty,
      );
      db.execute('DROP TRIGGER reject_reading_launch');
      final replay = await writer!.launchPinnedReading(
        checkpoint,
        [3, 2],
        title,
        request,
      );
      expect(replay.cursor, 0);
      expect(replay.sessionId, request);
      expect(replay.contentSnapshot.length, 2);
      expect(replay.status, 'paused');
      final pausedRetry = await writer!.launchPinnedReading(
        checkpoint,
        [3, 2],
        title,
        request,
      );
      expect(pausedRetry.contentSnapshot.id, replay.contentSnapshot.id);
      expect(pausedRetry.status, 'paused');
      await writer!.setRecoveryStatus(request, 'active');
      final activeRetry = await writer!.launchPinnedReading(
        checkpoint,
        [3, 2],
        title,
        request,
      );
      expect(activeRetry.contentSnapshot.id, replay.contentSnapshot.id);
      expect(activeRetry.status, 'active');
      expect(
        db
            .select('SELECT request_id FROM study_reading_practice_fork_v1')
            .single['request_id'],
        request,
      );
      expect(
        db.select('SELECT * FROM practice_sessions'),
        hasLength(sessions.length + 1),
      );
      final entries = await catalog.readPracticeContent(
        replay.contentSnapshot.id,
        fieldLabel: label,
      );
      expect(ids(entries.map((entry) => entry.word)), [
        words[3].id,
        words[2].id,
      ]);
      expect(db.select('SELECT * FROM practice_answer_receipts'), receipts);
      expect(db.select('SELECT * FROM word_memory_events'), events);
    },
  );

  test(
    'fork retains historical content and all occurrences, retries survive writer reopen',
    () async {
      final checkpoint = await finish();
      edit('new A', 1);
      app.clearWordbook(app.getSpecialWordbook('task')!.id);
      final fork = await writer!.forkPinnedOutcome(
        checkpoint,
        PinnedPracticeSubset.reinforce,
        requestId: 'reinforce-1',
      );
      final entries = (await catalog.readPracticeContent(
        fork.id,
        fieldLabel: label,
      )).map((p) => p.word).toList();
      expect(ids(entries), [sources[0].id, sources[1].id]);
      expect(entries.first.word, 'pinned A');
      await writer!.close();
      writer = await PracticeSessionWriter.open(
        path: app.dbPath,
        backupPath: backup,
      );
      expect(
        (await writer!.forkPinnedOutcome(
          checkpoint,
          PinnedPracticeSubset.reinforce,
          requestId: 'reinforce-1',
        )).id,
        fork.id,
      );
      await expectLater(
        writer!.forkPinnedOutcome(
          checkpoint,
          PinnedPracticeSubset.all,
          requestId: 'reinforce-1',
        ),
        throwsA(isA<PracticeWriterException>()),
      );
      final all = await writer!.forkPinnedOutcome(
        checkpoint,
        PinnedPracticeSubset.all,
        requestId: 'all-1',
      );
      expect(
        ids(
          (await catalog.readPracticeContent(
            all.id,
            fieldLabel: label,
          )).map((p) => p.word),
        ),
        ids(words),
      );
      final newContext = PracticeRecoveryContext.pinned(
        sessionId: 'retry-round',
        title: 'Retry',
        contentSnapshot: fork,
        shuffled: false,
      );
      await writer!.registerRecovery(newContext, view);
      expect(
        (await writer!.readPinnedRecovery(newContext.sessionId)).cursor,
        0,
      );
    },
  );

  test(
    'fork publication failure rolls back references and request marker',
    () async {
      final checkpoint = await finish();
      final db = app.isolatedConnection;
      final count = db
          .select('SELECT count(*) AS n FROM v2_practice_content_snapshots')
          .single['n'];
      db.execute(
        "CREATE TRIGGER fail_fork BEFORE INSERT ON v2_practice_content_forks BEGIN SELECT RAISE(ABORT,'injected fork failure'); END",
      );
      await expectLater(
        writer!.forkPinnedOutcome(
          checkpoint,
          PinnedPracticeSubset.all,
          requestId: 'fail-1',
        ),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(
        db
            .select('SELECT count(*) AS n FROM v2_practice_content_snapshots')
            .single['n'],
        count,
      );
      expect(db.select('SELECT * FROM v2_practice_content_forks'), isEmpty);
      db.execute('DROP TRIGGER fail_fork');
      final fork = await writer!.forkPinnedOutcome(
        checkpoint,
        PinnedPracticeSubset.all,
        requestId: 'fail-1',
      );
      expect(fork.length, 5);
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test(
    'stale checkpoints reject new work while a confirmed fork remains replayable',
    () async {
      final empty = await writer!.readPinnedRecovery(recovery.sessionId);
      expect((await writer!.readPinnedOutcome(empty)).uniqueCount, 0);
      await expectLater(
        writer!.forkPinnedOutcome(
          empty,
          PinnedPracticeSubset.reinforce,
          requestId: 'empty',
        ),
        throwsA(isA<PracticeWriterException>()),
      );
      final repeat = await writer!.forkPinnedOutcome(
        empty,
        PinnedPracticeSubset.all,
        requestId: 'repeat',
      );
      await writer!.submit(submission(0));
      await expectLater(
        writer!.readPinnedOutcome(empty),
        throwsA(isA<PracticeWriterException>()),
      );
      await expectLater(
        writer!.forkPinnedOutcome(
          empty,
          PinnedPracticeSubset.all,
          requestId: 'new',
        ),
        throwsA(isA<PracticeWriterException>()),
      );
      expect(
        (await writer!.forkPinnedOutcome(
          empty,
          PinnedPracticeSubset.all,
          requestId: 'repeat',
        )).id,
        repeat.id,
      );
    },
  );

  test(
    'cached results invalidate on external receipt changes and reject corrupt references',
    () async {
      final checkpoint = await finish();
      await writer!.close();
      writer = null;
      final ownership = PracticeWriterOwnership.acquire(app.dbPath);
      addTearDown(ownership.close);
      final ledger = NativePracticeSessionLedger.open(
        path: app.dbPath,
        backupPath: backup,
        owner: 'sqlite-mutex-v1:11111111-1111-4111-8111-111111111111',
      );
      try {
        expect(ledger.readPinnedOutcome(checkpoint).reinforceCount, 2);
        ledger.db.execute(
          "CREATE TEMP TRIGGER cache_rebuild_probe BEFORE INSERT ON pinned_outcome_items BEGIN SELECT RAISE(ABORT,'unexpected rebuild'); END",
        );
        expect(ledger.readPinnedOutcome(checkpoint).reinforceCount, 2);
        final db = app.isolatedConnection;
        final original =
            db
                    .select(
                      'SELECT payload FROM practice_answer_receipts WHERE question_index=2',
                    )
                    .single['payload']
                as String;
        final changed = jsonDecode(original) as Map;
        changed['quality'] = 4;
        changed['entry']['entryUid'] = ' ${sources.first.entryUid} ';
        db.execute(
          'UPDATE practice_answer_receipts SET payload=? WHERE question_index=2',
          [jsonEncode(changed)],
        );
        expect(
          () => ledger.readPinnedOutcome(checkpoint),
          throwsA(isA<SqliteException>()),
        );
        ledger.db.execute('DROP TRIGGER cache_rebuild_probe');
        expect(ledger.readPinnedOutcome(checkpoint).reinforceCount, 1);
        expect(ledger.readPinnedOutcome(checkpoint).uniqueCount, 3);
        changed['contentReference']['study_id'] = 'wrong';
        db.execute(
          'UPDATE practice_answer_receipts SET payload=? WHERE question_index=2',
          [jsonEncode(changed)],
        );
        expect(() => ledger.readPinnedOutcome(checkpoint), throwsStateError);
        db.execute(
          'UPDATE practice_answer_receipts SET payload=? WHERE question_index=2',
          [original],
        );
        expect(ledger.readPinnedOutcome(checkpoint).reinforceCount, 2);
      } finally {
        ledger.close();
        ownership.close();
      }
    },
  );

  test(
    'receipt batching and result pagination cross sixty without dropping positions',
    () async {
      final pin = await catalog.capturePracticeContent(
        wordbookId: app.getSpecialWordbook('task')!.id,
        orderedIds: List.generate(61, (index) => sources[index % 3].id!),
      );
      final context = PracticeRecoveryContext.pinned(
        sessionId: 'boundary',
        title: 'Boundary',
        contentSnapshot: pin,
        shuffled: false,
      );
      await writer!.registerRecovery(context, view);
      final entries = [words[0], words[1], words[3]];
      for (var index = 0; index < 61; index++) {
        await writer!.submit(
          PracticeSessionSubmission(
            question: PracticeQuestionIdentity(
              sessionId: context.sessionId,
              index: index,
            ),
            entry: entries[index % 3],
            remembered: false,
            createdAt: DateTime(2026, 11, 12),
            recoveryView: view,
            contentSnapshotId: pin.id,
            weakReasonIds: ['reason-$index'],
          ),
        );
      }
      final checkpoint = await writer!.readPinnedRecovery(context.sessionId);
      final outcome = await writer!.readPinnedOutcome(checkpoint);
      expect(outcome.attempts, 61);
      expect(outcome.uniqueCount, 3);
      expect(outcome.reinforceCount, 3);
      expect(outcome.reasonCounts, {
        'reason-58': 1,
        'reason-59': 1,
        'reason-60': 1,
      });
      expect(
        await writer!.readPinnedOutcomePositions(
          checkpoint,
          PinnedPracticeSubset.reinforce,
        ),
        [60, 58, 59],
      );
      expect(
        await writer!.readPinnedOutcomePositions(
          checkpoint,
          PinnedPracticeSubset.all,
        ),
        List.generate(60, (index) => index),
      );
      expect(
        await writer!.readPinnedOutcomePositions(
          checkpoint,
          PinnedPracticeSubset.all,
          offset: 60,
        ),
        [60],
      );
      final all = await writer!.forkPinnedOutcome(
        checkpoint,
        PinnedPracticeSubset.all,
        requestId: 'boundary-all',
      );
      expect(all.length, 61);
      expect(
        (await catalog.readPracticeContent(
          all.id,
          fieldLabel: label,
          offset: 60,
          limit: 1,
        )).single.word.id,
        sources[0].id,
      );
    },
  );

  test(
    'outcome envelopes reject inconsistent counts and unbounded reason summaries',
    () async {
      final checkpoint = await finish();
      final data = (await writer!.readPinnedOutcome(checkpoint)).toJson();
      expect(
        () => PinnedPracticeOutcome(checkpoint, {...data, 'unique': 6}),
        throwsFormatException,
      );
      expect(
        () => PinnedPracticeOutcome(checkpoint, {
          ...data,
          'reasons': {for (var i = 0; i < 257; i++) 'reason-$i': 1},
        }),
        throwsFormatException,
      );
      expect(
        () => PinnedPracticeOutcome(checkpoint, {
          ...data,
          'reasons': {List.filled(66000, 'x').join(): 1},
        }),
        throwsFormatException,
      );
    },
  );

  test(
    'actual AppState reads result entries and starts a new pinned retry controller',
    () async {
      final checkpoint = await finish();
      await writer!.close();
      writer = null;
      final settings = SettingsService(app);
      final state = AppState(
        database: app,
        settings: settings,
        wordbookRepository: LexiconWordbookRepositoryV2(
          catalog,
          presentation: () =>
              LexiconPresentationV2(revision: 'test', fieldLabel: label),
        ),
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(app, settings: settings),
      );
      try {
        expect(
          (await state.readPinnedPracticeOutcome(checkpoint)).uniqueCount,
          3,
        );
        expect(
          ids(
            await state.readPinnedPracticeOutcomeEntries(
              checkpoint,
              PinnedPracticeSubset.remembered,
            ),
          ),
          [sources[0].id, sources[2].id],
        );
        final fork = await state.forkPinnedPracticeOutcome(
          checkpoint,
          PinnedPracticeSubset.reinforce,
          requestId: 'app-retry',
        );
        final controller = await state.startPinnedPracticeSession(
          context: PracticeRecoveryContext.pinned(
            sessionId: 'app-retry',
            title: 'Retry',
            contentSnapshot: fork,
            shuffled: false,
          ),
          view: view,
          pageSize: 1,
        );
        try {
          await controller.prepare();
          expect(controller.currentWord!.id, sources[0].id);
          expect(controller.checkpoint.contentSnapshot.length, 2);
        } finally {
          await controller.close();
        }
      } finally {
        await state.closePracticePersistence();
        await catalog.close();
        state.dispose();
      }
    },
  );
}

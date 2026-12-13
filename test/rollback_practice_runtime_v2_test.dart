import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/models/lexicon_practice_content_snapshot_v2.dart';
import 'package:vocabulary_sleep_app/src/models/pinned_practice_launch_cursor.dart';
import 'package:vocabulary_sleep_app/src/models/pinned_practice_outcome.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_writer.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_launch_page.dart';
import 'test_support/rollback_practice_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RollbackPracticeHarness h;
  PracticeSessionWriter? writer;
  setUp(() async {
    h = RollbackPracticeHarness();
    await h.setUp();
  });
  tearDown(() async {
    await writer?.close();
    writer = null;
    await h.tearDown();
  });

  Future<PracticeSessionWriter> openWriter() async =>
      writer = await PracticeSessionWriter.open(
        path: h.database.dbPath,
        backupPath: p.join(h.directory, 'legacy.sqlite'),
      );
  Future<LexiconPracticeContentSnapshotV2> capture(List<int> ids) =>
      h.repository.capturePracticeContent(wordbookId: h.book, orderedIds: ids);
  PracticeRecoveryContext context(
    LexiconPracticeContentSnapshotV2 pin, {
    String id = 'new',
    bool rotate = false,
  }) => PracticeRecoveryContext.pinned(
    sessionId: id,
    title: 'New rollback practice',
    contentSnapshot: pin,
    rotationKey: rotate ? 'rollback-rotation' : null,
    rotationSource: rotate ? PracticeRoundSource.wholeWordbook.name : null,
    rotationSourceCount: rotate ? 4 : null,
    rotationBatchSize: rotate ? pin.length : null,
    rotationCursorAdvance: rotate ? pin.length : null,
  );
  PracticeSessionSubmission answer(
    LexiconPracticeContentSnapshotV2 pin,
    WordEntry word,
    int position, {
    String session = 'new',
    bool task = false,
  }) => PracticeSessionSubmission(
    question: PracticeQuestionIdentity(sessionId: session, index: position),
    entry: word,
    remembered: !task,
    addToTask: task,
    createdAt: DateTime(2026, 11, 20),
    recoveryView: h.view,
    contentSnapshotId: pin.id,
  );
  Matcher writerFailure(String message) => throwsA(
    isA<PracticeWriterException>().having(
      (e) => e.message,
      'reason',
      contains(message),
    ),
  );

  test(
    'new rotation, original historical recovery, verified receipts, tasks and forks coexist',
    () async {
      final pin = await capture([
        h.words[1].id!,
        h.words[0].id!,
        h.words[1].id!,
      ]);
      final entries = await h.repository.readPracticeContent(
        pin.id,
        offset: 0,
        limit: 3,
      );
      expect(entries.map((w) => w.word), ['live beta', 'alpha', 'live beta']);
      final engine = await openWriter();
      final ctx = context(pin, rotate: true);
      const rotation = PinnedPracticeLaunchCursor(
        expectedCursor: 0,
        startIndex: 0,
      );
      final start = await engine.launchPinnedPractice(
        ctx,
        h.view,
        rotation: rotation,
      );
      expect(start.cursor, 0);
      expect((await engine.readPinnedRecovery('saved')).cursor, 1);
      final forged = answer(
        pin,
        entries.first.copyWith(word: 'wrong displayed word'),
        0,
      );
      await expectLater(
        engine.submit(forged),
        writerFailure('differs from frozen legacy'),
      );
      final wrongRef = answer(
        pin,
        entries.first.copyWith(sourcePayloadJson: entries[1].sourcePayloadJson),
        0,
      );
      await expectLater(
        engine.submit(wrongRef),
        writerFailure('differs from frozen legacy'),
      );
      expect((await engine.readPinnedRecovery('new')).cursor, 0);
      final first = answer(pin, entries.first, 0, task: true);
      await engine.submit(first);
      final taskBook = h.database.getSpecialWordbook('task')!.id;
      h.sql.execute(
        "CREATE TRIGGER fail_ack BEFORE DELETE ON practice_task_outbox BEGIN SELECT RAISE(ABORT,'injected ack'); END",
      );
      await expectLater(
        engine.consumeTaskOutbox(),
        writerFailure('injected ack'),
      );
      expect(h.database.getWordsLite(taskBook), isEmpty);
      expect(h.sql.select('SELECT * FROM practice_task_outbox'), hasLength(1));
      h.sql.execute('DROP TRIGGER fail_ack');
      expect(await engine.consumeTaskOutbox(), 1);
      expect(h.database.getWordsLite(taskBook).single.id, entries.first.id);
      h.database.deleteWordByEntryIdentity(taskBook, entries.first);
      expect((await engine.submit(first))['replayed'], true);
      expect(await engine.consumeTaskOutbox(), 0);
      expect(h.database.getWordsLite(taskBook), isEmpty);
      await engine.submit(answer(pin, entries[1], 1));
      await engine.submit(answer(pin, entries[2], 2, task: true));
      final done = await engine.readPinnedRecovery('new');
      expect(done.status, 'completed');
      expect(
        (await engine.launchPinnedPractice(
          ctx,
          h.view,
          rotation: rotation,
        )).cursor,
        3,
      );
      final dashboard =
          jsonDecode(h.database.getSetting('practiceDashboard')!) as Map;
      expect(dashboard['launchCursors'], containsPair('rollback-rotation', 3));
      expect(
        (await engine.readPinnedRecoveryAnswers(done)).first.payload,
        first.payload,
      );
      final result = await engine.readPinnedOutcome(done);
      expect(result.uniqueCount, 2);
      expect(result.rememberedCount, 1);
      final fork = await engine.forkPinnedOutcome(
        done,
        PinnedPracticeSubset.reinforce,
        requestId: 'again',
      );
      await expectLater(
        engine.forkPinnedOutcome(
          await engine.readPinnedRecovery('saved'),
          PinnedPracticeSubset.all,
          requestId: 'again',
        ),
        writerFailure('belongs to another content source'),
      );
      expect(
        (await engine.forkPinnedOutcome(
          done,
          PinnedPracticeSubset.reinforce,
          requestId: 'again',
        )).id,
        fork.id,
      );
      expect(
        (await h.repository.readPracticeContent(
          fork.id,
          offset: 0,
          limit: 2,
        )).single.word,
        'live beta',
      );
      await expectLater(
        h.repository.capturePracticeContent(
          wordbookId: h.book,
          orderedIds: [entries.first.id!],
          requestId: fork.id,
        ),
        throwsStateError,
      );
      await engine.close();
      writer = null;
      final reopened = await openWriter();
      final again = await reopened.launchPinnedPractice(
        context(fork, id: 'again'),
        h.view,
      );
      expect(again.cursor, 0);
      expect((await reopened.readPinnedRecovery('new')).cursor, 3);
      expect((await reopened.readPinnedRecovery('saved')).cursor, 1);
      expect(
        h.sql
            .select('SELECT count(*) AS n FROM word_memory_events')
            .single['n'],
        4,
      );
    },
  );

  test(
    'deleted new source preserves receipt and report while refusing later answer and dropping stale intent',
    () async {
      h.database.addWord(
        h.book,
        const WordEntryPayload(word: 'local new', fields: []),
      );
      final local = h.database
          .getWordsLite(h.book)
          .singleWhere((w) => w.word == 'local new');
      final pin = await capture([local.id!, local.id!]);
      final entry = (await h.repository.readPracticeContent(
        pin.id,
        offset: 0,
        limit: 1,
      )).single;
      final engine = await openWriter();
      await engine.registerRecovery(context(pin), h.view);
      final first = answer(pin, entry, 0, task: true);
      await engine.submit(first);
      await engine.close();
      writer = null;
      h.database.deleteWordByEntryIdentity(h.book, local);
      final reopened = await openWriter();
      final checkpoint = await reopened.readPinnedRecovery('new');
      expect(
        (await reopened.readPinnedRecoveryAnswers(checkpoint)).single.payload,
        first.payload,
      );
      expect((await reopened.readPinnedOutcome(checkpoint)).uniqueCount, 1);
      expect((await reopened.submit(first))['replayed'], true);
      await expectLater(
        reopened.submit(answer(pin, entry, 1)),
        writerFailure('identity is no longer current'),
      );
      expect((await reopened.readPinnedRecovery('new')).cursor, 1);
      expect(await reopened.consumeTaskOutbox(), 1);
      expect(
        h.database.getWordsLite(h.database.getSpecialWordbook('task')!.id),
        isEmpty,
      );
    },
  );

  test(
    'original capture storage gains session tables without changing content',
    () async {
      h.database.addWord(
        h.book,
        const WordEntryPayload(word: 'ordinary local', fields: []),
      );
      final local = h.database
          .getWordsLite(h.book)
          .singleWhere((w) => w.word == 'ordinary local');
      final pin = await capture([local.id!]);
      final before = h.sql
          .select('SELECT * FROM lexicon_rollback_capture_contents')
          .single;
      for (final table in [
        'sessions',
        'launches',
        'forks',
        'requests',
        'session_meta',
      ]) {
        h.sql.execute('DROP TABLE lexicon_rollback_capture_$table');
      }
      final engine = await openWriter();
      final ctx = context(pin);
      await engine.launchPinnedPractice(ctx, h.view);
      expect(
        h.sql.select('SELECT * FROM lexicon_rollback_capture_contents').single,
        before,
      );
      expect(
        h.sql
            .select('SELECT request_id FROM lexicon_rollback_capture_requests')
            .single['request_id'],
        pin.id,
      );
      final entry = (await h.repository.readPracticeContent(
        pin.id,
        offset: 0,
        limit: 1,
      )).single;
      await engine.submit(answer(pin, entry, 0, task: true));
      expect(await engine.consumeTaskOutbox(), 1);
      final copy = h.database
          .getWordsLite(h.database.getSpecialWordbook('task')!.id)
          .single;
      expect(copy.word, entry.word);
      expect(copy.id, isNot(entry.id));
    },
  );

  testWidgets(
    'ordinary launch page captures the current legacy word and submits format 3',
    (tester) async {
      await h.mount(
        tester,
        PracticeSessionLaunchPage(
          title: 'Fresh rollback practice',
          words: h.database.getWordsLiteByIds(h.book, [h.words[1].id!]),
          wordbookId: h.book,
        ),
        settle: false,
      );
      final remembered = find.widgetWithText(FilledButton, 'Remembered');
      await tester.runAsync(() async {
        for (var i = 0; i < 75 && remembered.evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump(const Duration(milliseconds: 100));
        }
      });
      expect(find.text('live beta'), findsWidgets);
      expect(remembered, findsOneWidget);
      await h.tap(tester, remembered, settle: false);
      await tester.runAsync(() => h.state.waitForPracticeSubmission());
      final rows = h.sql.select('''SELECT r.payload,c.status
      FROM lexicon_rollback_capture_launches l
      JOIN practice_answer_receipts r USING(session_id)
      JOIN practice_session_recovery c USING(session_id)''');
      expect(rows.single['status'], 'completed');
      expect(
        (jsonDecode(rows.single['payload'] as String)
            as Map)['contentReference'],
        containsPair('schema', 'lexicon.legacy.ref.v1'),
      );
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );
}

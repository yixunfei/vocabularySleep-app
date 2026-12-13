import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_practice_content_snapshot_v2.dart';
import 'package:vocabulary_sleep_app/src/models/pinned_practice_outcome.dart';
import 'package:vocabulary_sleep_app/src/models/pinned_practice_launch_cursor.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/repositories/native_practice_session_ledger.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_writer_ownership.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_rollback_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_rollback_practice_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import 'support/lexicon_shadow_process_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final view = PracticeSessionPreferences.defaults.toJsonMap();
  late Directory root;
  late String legacy, current, content;
  late int book;
  var sequence = 0;
  late LexiconPracticeContentSnapshotV2 snapshot, priorFork;
  late PracticeRecoveryContext context;
  late List<WordEntry> words;
  void edit(String path, void Function(Database) action) {
    final db = sqlite3.open(path);
    try {
      action(db);
    } finally {
      db.dispose();
    }
  }

  void seal(String path) =>
      edit(path, (db) => db.execute('PRAGMA journal_mode=DELETE'));
  String digest(String path) =>
      sha256.convert(File(path).readAsBytesSync()).toString();
  T ledger<T>(String path, T Function(NativePracticeSessionLedger) action) {
    seal(path);
    final backup = p.join(root.path, 'backup-${sequence++}.sqlite');
    File(path).copySync(backup);
    final owner = PracticeWriterOwnership.acquire(path);
    NativePracticeSessionLedger? writer;
    try {
      writer = NativePracticeSessionLedger.open(
        path: path,
        backupPath: backup,
        owner: 'sqlite-mutex-v1:11111111-1111-4111-8111-111111111111',
      );
      return action(writer);
    } finally {
      writer?.close();
      owner.close();
      seal(path);
    }
  }

  PracticeSessionSubmission answer(
    int index, {
    String session = 'source',
    String? pin,
    WordEntry? word,
    bool task = false,
  }) => PracticeSessionSubmission(
    question: PracticeQuestionIdentity(sessionId: session, index: index),
    entry: word ?? words[index],
    remembered: index > 0,
    addToTask: task,
    createdAt: DateTime(2026, 11, 13),
    recoveryView: view,
    contentSnapshotId: pin ?? snapshot.id,
  );
  Future<String> create() async => (await createLexiconLegacyRollbackV2(
    legacyCheckpointPath: legacy,
    currentCheckpointPath: current,
    outputRoot: root.path,
    fieldLabel: (key) => key,
  )).directory;
  PracticeSessionSubmission pendingTask({String session = 'task'}) {
    final submission = answer(0, session: session, task: true);
    ledger(current, (writer) {
      writer.launchPinnedPractice(
        PracticeRecoveryContext.pinned(
          sessionId: session,
          title: 'Task',
          contentSnapshot: snapshot,
        ).definition,
        view,
        null,
      );
      writer.commit(session, 0, submission.payload);
      writer.setRecoveryStatus(session, 'paused');
    });
    return submission;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lrsess-');
    final fixture = await createShadowProcessFixture(root.path);
    legacy = fixture['source'] as String;
    book = fixture['book'] as int;
    final job = fixture['job'] as String;
    await resumeLexiconShadowAdoptionV2(job);
    current = p.join(job, 'application.sqlite');
    content = p.join(job, 'content');
    var app = await AppDatabaseService.openIsolated(current);
    var catalog = await LexiconApplicationCatalogV2.open(app, content);
    try {
      snapshot = await catalog.capturePracticeContent(
        wordbookId: book,
        orderedIds: [1, 2, 1],
      );
      words = (await catalog.readPracticeContent(
        snapshot.id,
        fieldLabel: (key) => key,
      )).map((p) => p.word).toList();
      context = PracticeRecoveryContext.pinned(
        sessionId: 'source',
        title: 'Pinned',
        contentSnapshot: snapshot,
      );
    } finally {
      await catalog.close();
      app.dispose();
    }
    ledger(current, (writer) {
      writer.launchPinnedPractice(context.definition, view, null);
      writer.commit('source', 0, answer(0).payload);
      writer.setRecoveryStatus('source', 'paused');
      priorFork = writer.forkPinnedOutcome(
        writer.readPinnedRecovery('source'),
        PinnedPracticeSubset.all,
        'before-rollback',
      );
      final abandoned = PracticeRecoveryContext.pinned(
        sessionId: 'abandoned',
        title: 'Stopped',
        contentSnapshot: priorFork,
      );
      writer.launchPinnedPractice(abandoned.definition, view, null);
      writer.setRecoveryStatus('abandoned', 'abandoned');
    });
    app = await AppDatabaseService.openIsolated(current);
    catalog = await LexiconApplicationCatalogV2.open(app, content);
    try {
      final word = app.getWordsLiteByIds(book, [1]).single;
      final draft = await catalog.loadEditDraft(word);
      await catalog.saveOverlay(
        summary: word,
        expectedContentRevision: draft.upstream.revision,
        expectedOverlayVersion: draft.overlayVersion,
        operations: [
          LexiconOverlayOp.set(['lemma'], 'current after capture'),
        ],
        eventId: 'after-pin',
      );
    } finally {
      await catalog.close();
      app.dispose();
    }
    edit(current, (db) {
      db.execute(
        'ALTER TABLE practice_session_recovery ADD COLUMN opaque TEXT',
      );
      db.execute(
        "UPDATE practice_session_recovery SET opaque=CAST(x'80ff00' AS TEXT)",
      );
    });
    seal(legacy);
    seal(current);
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });

  test(
    'pending task preserves bytes and identity; ack replay does not restore removal',
    () async {
      final submission = pendingTask();
      late String original;
      edit(current, (db) {
        original =
            db
                    .select('SELECT entry_json FROM practice_task_outbox')
                    .single['entry_json']
                as String;
        db.execute('ALTER TABLE practice_task_outbox ADD COLUMN opaque TEXT');
        db.execute(
          "UPDATE practice_task_outbox SET rowid=19,opaque=CAST(x'80ff00' AS TEXT)",
        );
      });
      final sourceSha = digest(current);
      final directory = await create();
      await verifyLexiconLegacyRollbackV2(directory);
      final path = p.join(directory, 'application.sqlite');
      ledger(path, (writer) {
        final row = writer.db
            .select(
              'SELECT rowid,entry_json,hex(opaque) AS opaque FROM practice_task_outbox',
            )
            .single;
        expect(row['rowid'], 19);
        expect(row['entry_json'], original);
        expect(row['opaque'], '80FF00');
        expect(writer.consumeTaskOutbox(), 1);
        final taskBook = writer.projections.getSpecialWordbook('task')!.id;
        final member = writer.projections.getWordsLite(taskBook).single;
        expect(member.id, words.first.id);
        expect(member.entryUid, words.first.entryUid);
        expect(member.word, 'current after capture');
        expect(
          writer.db.select('SELECT * FROM words WHERE wordbook_id=?', [
            taskBook,
          ]),
          isEmpty,
        );
        writer.projections.deleteWordByEntryIdentity(taskBook, words.first);
        writer.commit('task', 0, submission.payload);
        expect(writer.consumeTaskOutbox(), 0);
        expect(writer.projections.getWordsLite(taskBook), isEmpty);
        // New pending intents still work with the retained nullable extra column.
        writer.launchPinnedPractice(
          PracticeRecoveryContext.pinned(
            sessionId: 'after',
            title: 'After',
            contentSnapshot: snapshot,
          ).definition,
          view,
          null,
        );
        writer.commit(
          'after',
          0,
          answer(0, session: 'after', task: true).payload,
        );
      });
      ledger(path, (writer) {
        expect(writer.consumeTaskOutbox(), 1);
        expect(writer.consumeTaskOutbox(), 0);
        expect(
          writer.db.select('SELECT * FROM word_memory_events'),
          hasLength(3),
        );
      });
      expect(digest(current), sourceSha);
    },
  );

  test(
    'task acknowledgement failure rolls back membership and setting before retry',
    () async {
      pendingTask();
      final path = p.join(await create(), 'application.sqlite');
      ledger(path, (writer) {
        final before = writer.projections.getSetting('taskWords');
        final taskBook = writer.projections.getSpecialWordbook('task')!.id;
        writer.db.execute(
          "CREATE TRIGGER fail_ack BEFORE DELETE ON practice_task_outbox BEGIN SELECT RAISE(ABORT,'injected'); END",
        );
        expect(
          () => writer.consumeTaskOutbox(),
          throwsA(isA<SqliteException>()),
        );
        expect(writer.projections.getWordsLite(taskBook), isEmpty);
        expect(writer.projections.getSetting('taskWords'), before);
        expect(
          writer.db.select('SELECT * FROM practice_task_outbox'),
          hasLength(1),
        );
        writer.db.execute('DROP TRIGGER fail_ack');
      });
      ledger(path, (writer) => expect(writer.consumeTaskOutbox(), 1));
    },
  );

  for (final mutation in [
    'entry',
    'plain',
    'oversized',
    'receipt',
    'queue',
    'orphan',
  ]) {
    test(
      'rollback rejects $mutation task intent without changing the source',
      () async {
        pendingTask();
        edit(current, (db) {
          switch (mutation) {
            case 'entry':
              db.execute(
                "UPDATE practice_task_outbox SET entry_json=json_set(entry_json,'\$.entry.word','forged')",
              );
            case 'plain':
              db.execute(
                "UPDATE practice_task_outbox SET entry_json=json_extract(entry_json,'\$.entry')",
              );
            case 'oversized':
              db.execute('UPDATE practice_task_outbox SET entry_json=?', [
                ' ' * 16385,
              ]);
            case 'receipt':
              db.execute(
                "UPDATE practice_answer_receipts SET payload=json_set(payload,'\$.addToTask',json('false')) WHERE session_id='task'",
              );
            case 'queue':
              db.execute(
                "UPDATE practice_sessions SET cursor=0 WHERE session_id='task'",
              );
            case 'orphan':
              db.execute(
                "UPDATE practice_task_outbox SET session_id='missing'",
              );
          }
        });
        final before = digest(current);
        await expectLater(create(), throwsA(isA<FormatException>()));
        expect(digest(current), before);
      },
    );
  }

  test(
    'runtime refuses a rewritten or unwrapped pinned task before acknowledging',
    () async {
      pendingTask();
      final path = p.join(await create(), 'application.sqlite');
      ledger(path, (writer) {
        final original =
            writer.db
                    .select('SELECT entry_json FROM practice_task_outbox')
                    .single['entry_json']
                as String;
        final decoded = jsonDecode(original) as Map;
        for (final value in [
          jsonEncode(decoded['entry']),
          jsonEncode({...decoded, 'contentSnapshotId': priorFork.id}),
        ]) {
          writer.db.execute('UPDATE practice_task_outbox SET entry_json=?', [
            value,
          ]);
          expect(() => writer.consumeTaskOutbox(), throwsFormatException);
          expect(
            writer.db.select('SELECT * FROM practice_task_outbox'),
            hasLength(1),
          );
        }
        writer.db.execute('UPDATE practice_task_outbox SET entry_json=?', [
          original,
        ]);
        expect(writer.consumeTaskOutbox(), 1);
      });
    },
  );

  test(
    'last-word deletion of a valid pending intent prevents publication',
    () async {
      pendingTask();
      await expectLater(
        createLexiconLegacyRollbackInWorkerV2(
          legacyCheckpointPath: legacy,
          currentCheckpointPath: current,
          outputRoot: root.path,
          fieldLabel: (key) => key,
          onWord: (count) async {
            if (count != 2) return;
            final staged = root.listSync().whereType<Directory>().singleWhere(
              (d) => p.basename(d.path).startsWith('.lr-'),
            );
            edit(
              p.join(staged.path, 'application.sqlite'),
              (db) => db.execute('DELETE FROM practice_task_outbox'),
            );
          },
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'reason',
            contains('practice_task_outbox'),
          ),
        ),
      );
    },
  );

  test(
    'outbox validation crosses 64 rows and accepts equivalent JSON without rewriting',
    () async {
      ledger(current, (writer) {
        for (var i = 0; i < 65; i++) {
          final session = 'batch-$i';
          writer.launchPinnedPractice(
            PracticeRecoveryContext.pinned(
              sessionId: session,
              title: 'Batch',
              contentSnapshot: snapshot,
            ).definition,
            view,
            null,
          );
          writer.commit(
            session,
            0,
            answer(0, session: session, task: true).payload,
          );
        }
      });
      late String original;
      edit(current, (db) {
        original =
            db
                    .select(
                      "SELECT entry_json FROM practice_task_outbox WHERE session_id='batch-9'",
                    )
                    .single['entry_json']
                as String;
        db.execute(
          "UPDATE practice_task_outbox SET rowid=-8 WHERE session_id='batch-0'",
        );
        db.execute(
          "UPDATE practice_task_outbox SET entry_json='{}' WHERE session_id='batch-9'",
        );
      });
      await expectLater(create(), throwsFormatException);
      final decoded = jsonDecode(original) as Map;
      final reordered = const JsonEncoder.withIndent(' ').convert({
        for (final key in decoded.keys.toList().reversed) key: decoded[key],
      });
      edit(
        current,
        (db) => db.execute(
          "UPDATE practice_task_outbox SET entry_json=? WHERE session_id='batch-9'",
          [reordered],
        ),
      );
      final directory = await create();
      await verifyLexiconLegacyRollbackV2(directory);
      final path = p.join(directory, 'application.sqlite');
      ledger(path, (writer) {
        expect(
          writer.db
              .select(
                "SELECT entry_json FROM practice_task_outbox WHERE session_id='batch-9'",
              )
              .single['entry_json'],
          reordered,
        );
        expect(writer.consumeTaskOutbox(), 64);
        expect(
          writer.db.select('SELECT * FROM practice_task_outbox'),
          hasLength(1),
        );
      });
      ledger(path, (writer) {
        expect(writer.consumeTaskOutbox(), 1);
        expect(writer.consumeTaskOutbox(), 0);
        expect(
          writer.projections.getWordsLite(
            writer.projections.getSpecialWordbook('task')!.id,
          ),
          hasLength(1),
        );
      });
    },
  );

  test(
    'completed legacy temporary task retains copy semantics after rollback',
    () async {
      const entry = WordEntry(word: 'temporary', wordbookId: 0, fields: []);
      final submission = PracticeSessionSubmission(
        question: const PracticeQuestionIdentity(
          sessionId: 'legacy-task',
          index: 0,
        ),
        entry: entry,
        remembered: false,
        addToTask: true,
        createdAt: DateTime(2026, 11, 13),
      );
      ledger(current, (writer) {
        writer.startSession('legacy-task', 'Legacy', [null]);
        writer.commit('legacy-task', 0, submission.payload);
      });
      final directory = await create();
      await verifyLexiconLegacyRollbackV2(directory);
      ledger(p.join(directory, 'application.sqlite'), (writer) {
        expect(writer.consumeTaskOutbox(), 1);
        final taskBook = writer.projections.getSpecialWordbook('task')!.id;
        final copy = writer.projections.getWordsLite(taskBook).single;
        expect(copy.word, 'temporary');
        expect(copy.wordbookId, taskBook);
        writer.commit('legacy-task', 0, submission.payload);
        expect(writer.consumeTaskOutbox(), 0);
      });
    },
  );

  test(
    'paused session resumes by original pins, receipts replay, reports and forks survive reopen',
    () async {
      final before = digest(current), originalSha = digest(legacy);
      final directory = await create();
      await verifyLexiconLegacyRollbackV2(directory);
      final path = p.join(directory, 'application.sqlite');
      final frozen = await LexiconRollbackPracticeV2.open(directory);
      late LexiconPracticeContentSnapshotV2 again;
      try {
        ledger(path, (writer) {
          final cp = writer.readPinnedRecovery('source');
          expect(cp.status, 'paused');
          expect(cp.cursor, 1);
          expect(
            writer
                .readPinnedRecoveryAnswers('source', snapshot.id, 1, 0, 60)
                .single
                .payload,
            answer(0).payload,
          );
          expect(writer.readPinnedRecovery('abandoned').status, 'abandoned');
          writer.commit('source', 0, answer(0).payload);
          expect(
            writer.db
                .select('SELECT count(*) n FROM word_memory_events')
                .single['n'],
            1,
          );
          final page = frozen.page(
            snapshot.id,
            offset: 0,
            limit: 3,
            fieldLabel: (key) => key,
          );
          expect(page.map((p) => p.word.word), [
            'personal-0',
            'personal-1',
            'personal-0',
          ]);
          writer.commit('source', 1, answer(1, word: page[1].word).payload);
          writer.commit('source', 2, answer(2, word: page[2].word).payload);
          final done = writer.readPinnedRecovery('source');
          expect(done.status, 'completed');
          expect(done.cursor, 3);
          final report = writer.readPinnedOutcome(done);
          expect(report.uniqueCount, 2);
          expect(report.rememberedCount, 2);
          again = writer.forkPinnedOutcome(
            done,
            PinnedPracticeSubset.remembered,
            'after-rollback',
          );
          expect(
            writer
                .forkPinnedOutcome(
                  done,
                  PinnedPracticeSubset.remembered,
                  'after-rollback',
                )
                .id,
            again.id,
          );
          expect(
            writer
                .forkPinnedOutcome(
                  cp,
                  PinnedPracticeSubset.all,
                  'before-rollback',
                )
                .id,
            priorFork.id,
          );
          final repeated = frozen.page(
            again.id,
            offset: 0,
            limit: 60,
            fieldLabel: (key) => key,
          );
          expect(repeated.map((p) => p.word.id), [1, 2]);
          expect(repeated.map((p) => p.word.word), [
            'personal-0',
            'personal-1',
          ]);
          final retry = PracticeRecoveryContext.pinned(
            sessionId: 'retry',
            title: 'Repeat',
            contentSnapshot: again,
          );
          writer.launchPinnedPractice(retry.definition, view, null);
          writer.commit(
            'retry',
            0,
            answer(
              0,
              session: 'retry',
              pin: again.id,
              word: repeated.first.word,
            ).payload,
          );
          writer.setRecoveryStatus('retry', 'paused');
          expect(writer.db.select('PRAGMA foreign_key_check'), isEmpty);
        });
      } finally {
        frozen.close();
      }
      ledger(path, (writer) {
        expect(writer.readPinnedRecovery('source').cursor, 3);
        expect(writer.readPinnedRecovery('retry').cursor, 1);
        expect(
          writer
              .readPinnedRecoveryAnswers('source', snapshot.id, 3, 0, 60)
              .first
              .payload,
          answer(0).payload,
        );
        expect(
          writer.db
              .select('SELECT count(*) n FROM word_memory_events')
              .single['n'],
          4,
        );
      });
      final reopened = await LexiconRollbackPracticeV2.open(directory);
      try {
        expect(
          reopened
              .positions(again.id, [1, 0], fieldLabel: (key) => key)
              .map((p) => p.word.id),
          [2, 1],
        );
      } finally {
        reopened.close();
      }
      expect(digest(current), before);
      expect(digest(legacy), originalSha);
    },
  );

  test(
    'completed and active source checkpoints retain their real committed history',
    () async {
      ledger(current, (writer) {
        writer.commit('source', 1, answer(1).payload);
        writer.commit('source', 2, answer(2).payload);
      });
      final directory = await create();
      ledger(p.join(directory, 'application.sqlite'), (writer) {
        expect(writer.readPinnedRecovery('source').status, 'completed');
        expect(
          writer
              .readPinnedOutcome(writer.readPinnedRecovery('source'))
              .uniqueCount,
          2,
        );
      });
      ledger(current, (writer) {
        final active = PracticeRecoveryContext.pinned(
          sessionId: 'active',
          title: 'Active',
          contentSnapshot: snapshot,
        );
        writer.launchPinnedPractice(active.definition, view, null);
      });
      final activeDirectory = await create();
      ledger(p.join(activeDirectory, 'application.sqlite'), (writer) {
        expect(writer.readPinnedRecovery('active').status, 'active');
      });
    },
  );

  test(
    'wrong receipt reference and damaged queue refuse conversion without touching source',
    () async {
      edit(
        current,
        (db) => db.execute(
          "UPDATE practice_answer_receipts SET payload=json_set(payload,'\$.contentReference.study_id','wrong') WHERE session_id='source'",
        ),
      );
      final before = digest(current);
      await expectLater(create(), throwsStateError);
      expect(digest(current), before);
      edit(current, (db) {
        db.execute(
          "UPDATE practice_answer_receipts SET payload=? WHERE session_id='source'",
          [answer(0).payload],
        );
        db.execute(
          "UPDATE practice_session_queue SET word_id=2 WHERE session_id='source' AND question_index=0",
        );
      });
      await expectLater(create(), throwsFormatException);
    },
  );

  test(
    'rotation launch replay after rollback does not advance its dashboard cursor twice',
    () async {
      final rotated = PracticeRecoveryContext.pinned(
        sessionId: 'rotation',
        title: 'Rotation',
        contentSnapshot: snapshot,
        rotationKey: 'round',
        rotationSource: PracticeRoundSource.wholeWordbook.name,
        rotationSourceCount: 3,
        rotationBatchSize: 3,
        rotationCursorAdvance: 2,
      );
      const cursor = PinnedPracticeLaunchCursor(
        expectedCursor: 0,
        startIndex: 0,
      );
      ledger(
        current,
        (writer) =>
            writer.launchPinnedPractice(rotated.definition, view, cursor),
      );
      final directory = await create();
      ledger(p.join(directory, 'application.sqlite'), (writer) {
        final before = writer.db
            .select("SELECT value FROM settings WHERE key='practiceDashboard'")
            .single['value'];
        expect(
          writer.launchPinnedPractice(rotated.definition, view, cursor).cursor,
          0,
        );
        expect(
          writer.db
              .select(
                "SELECT value FROM settings WHERE key='practiceDashboard'",
              )
              .single['value'],
          before,
        );
      });
    },
  );

  test(
    'existing subset forks retain the historical receipt prefix after source advances',
    () async {
      late LexiconPracticeContentSnapshotV2 remembered, reinforce;
      ledger(current, (writer) {
        writer.commit('source', 1, answer(1).payload);
        final cp = writer.readPinnedRecovery('source');
        expect(
          writer.db
              .select(
                "SELECT hex(opaque) value FROM practice_session_recovery WHERE session_id='source'",
              )
              .single['value'],
          '80FF00',
        );
        remembered = writer.forkPinnedOutcome(
          cp,
          PinnedPracticeSubset.remembered,
          'old-remembered',
        );
        reinforce = writer.forkPinnedOutcome(
          cp,
          PinnedPracticeSubset.reinforce,
          'old-reinforce',
        );
        writer.commit('source', 2, answer(2).payload);
      });
      final directory = await create();
      final frozen = await LexiconRollbackPracticeV2.open(directory);
      try {
        expect(
          frozen
              .page(
                remembered.id,
                offset: 0,
                limit: 60,
                fieldLabel: (key) => key,
              )
              .single
              .word
              .id,
          2,
        );
        expect(
          frozen
              .page(
                reinforce.id,
                offset: 0,
                limit: 60,
                fieldLabel: (key) => key,
              )
              .single
              .word
              .id,
          1,
        );
      } finally {
        frozen.close();
      }
      edit(
        current,
        (db) => db.execute(
          "UPDATE v2_practice_content_forks SET source_cursor=3 WHERE request_id='old-reinforce'",
        ),
      );
      await expectLater(create(), throwsStateError);
    },
  );

  test(
    'unexpected launch rotation and custom pin triggers are explicitly refused',
    () async {
      edit(
        current,
        (db) => db.execute(
          "UPDATE v2_practice_launches SET cursor_json='{}' WHERE session_id='source'",
        ),
      );
      await expectLater(create(), throwsStateError);
      edit(
        current,
        (db) => db.execute(
          "UPDATE v2_practice_launches SET cursor_json='null'; CREATE TRIGGER custom_pin AFTER INSERT ON v2_practice_content_items BEGIN SELECT 1; END",
        ),
      );
      await expectLater(create(), throwsStateError);
    },
  );

  test(
    'last-word callback cannot rewrite a valid recovery preference before publication',
    () async {
      await expectLater(
        createLexiconLegacyRollbackInWorkerV2(
          legacyCheckpointPath: legacy,
          currentCheckpointPath: current,
          outputRoot: root.path,
          fieldLabel: (key) => key,
          onWord: (count) async {
            if (count != 2) return;
            final staged = root.listSync().whereType<Directory>().singleWhere(
              (d) => p.basename(d.path).startsWith('.lr-'),
            );
            edit(
              p.join(staged.path, 'application.sqlite'),
              (db) => db.execute(
                "UPDATE practice_session_recovery SET view_json=json_set(view_json,'\$.autoPlayPronunciation',json('true')) WHERE session_id='source'",
              ),
            );
          },
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'reason',
            contains('preserved practice history'),
          ),
        ),
      );
    },
  );

  test(
    'fork provenance mismatch is rejected before rewriting the candidate',
    () async {
      edit(
        current,
        (db) => db.execute(
          'UPDATE v2_practice_content_forks SET subset=? WHERE request_id=?',
          ['remembered', 'before-rollback'],
        ),
      );
      await expectLater(create(), throwsStateError);
    },
  );

  test(
    'subset mapping failure rolls back its new snapshot, pins and fork request together',
    () async {
      final directory = await create();
      final path = p.join(directory, 'application.sqlite');
      ledger(path, (writer) {
        final cp = writer.readPinnedRecovery('source');
        final before = writer.db
            .select('SELECT count(*) n FROM v2_practice_content_snapshots')
            .single['n'];
        writer.db.execute(
          "CREATE TRIGGER reject_frozen_mapping BEFORE INSERT ON lexicon_rollback_practice_positions BEGIN SELECT RAISE(ABORT,'mapping fault'); END",
        );
        expect(
          () =>
              writer.forkPinnedOutcome(cp, PinnedPracticeSubset.all, 'failed'),
          throwsA(isA<SqliteException>()),
        );
        expect(
          writer.db
              .select('SELECT count(*) n FROM v2_practice_content_snapshots')
              .single['n'],
          before,
        );
        expect(
          writer.db.select(
            "SELECT 1 FROM v2_practice_content_forks WHERE request_id='failed'",
          ),
          isEmpty,
        );
        writer.db.execute('DROP TRIGGER reject_frozen_mapping');
        expect(
          writer
              .forkPinnedOutcome(cp, PinnedPracticeSubset.all, 'failed')
              .length,
          3,
        );
      });
    },
  );

  test(
    'changing a frozen mapping to a different study occurrence cannot load wrong content',
    () async {
      final directory = await create();
      edit(
        p.join(directory, 'application.sqlite'),
        (db) => db.execute(
          'UPDATE lexicon_rollback_practice_positions SET frozen_question_index=1 WHERE snapshot_id=? AND question_index=0',
          [snapshot.id],
        ),
      );
      final frozen = await LexiconRollbackPracticeV2.open(directory);
      try {
        expect(
          () => frozen.page(
            snapshot.id,
            offset: 0,
            limit: 1,
            fieldLabel: (key) => key,
          ),
          throwsStateError,
        );
      } finally {
        frozen.close();
      }
    },
  );
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/pinned_practice_outcome.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_practice_content_store_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_writer.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'support/lexicon_package_fixture.dart';
import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const request = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const another = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  const explicit = PracticeContentScopeV2.explicitQueue;
  final view = PracticeSessionPreferences.defaults.toJsonMap();
  late PinnedPracticeUiHarness h;
  setUp(() async {
    h = PinnedPracticeUiHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());

  Future<LexiconPracticeContentSnapshotV2> capture({
    String id = request,
    List<int>? ids,
    int? book,
    PracticeContentScopeV2 scope = PracticeContentScopeV2.wordbook,
  }) => h.state.capturePinnedPracticeContent(
    wordbookId: book ?? h.words.first.wordbookId,
    orderedIds: ids ?? h.words.map((w) => w.id!).toList(),
    requestId: id,
    scope: scope,
  );

  int count(String table) =>
      h.sql.select('SELECT count(*) AS n FROM $table').single['n'] as int;

  Future<WordEntry> secondBook() async {
    final fixture = await LexiconPackageFixture.create(
      p.join(h.temp.path, 'second'),
      lemma: 'second book',
    );
    const book = '55555555-5555-4555-8555-555555555555';
    fixture.manifest['book']['book_id'] = book;
    fixture.items.single['book_id'] = book;
    final db = sqlite3.open(p.join(fixture.root.path, 'content.sqlite'));
    db.execute('UPDATE books SET book_id=?,detail=?', [
      book,
      jsonEncode(fixture.manifest['book']),
    ]);
    db.execute('UPDATE book_items SET book_id=?', [book]);
    db.dispose();
    await fixture.writeShard('items', fixture.items);
    await fixture.resignDatabase();
    final id = await h.catalog.installNewBook(
      fixture.root.path,
      name: 'Second',
      glossLanguage: 'zh',
    );
    return h.database.getWordsLite(id).single;
  }

  void restoreSchemaOne() {
    h.sql.execute('''
      DROP INDEX v2_practice_capture_request;
      ALTER TABLE v2_practice_content_snapshots DROP COLUMN capture_request_id;
      ALTER TABLE v2_practice_content_snapshots DROP COLUMN scope_kind;
      UPDATE v2_practice_content_meta SET version=1;
    ''');
  }

  test(
    'explicit cross-book queue keeps identities through answers and forks',
    () async {
      final other = await secondBook();
      final ids = [h.words[0].id!, other.id!, h.words[0].id!];
      await expectLater(capture(ids: ids), throwsStateError);
      expect(count('v2_practice_content_snapshots'), 0);
      final pin = await capture(ids: ids, scope: explicit);
      expect(pin.scope, explicit);
      expect(
        LexiconPracticeContentSnapshotV2.fromJson(pin.toJson()).scope,
        explicit,
      );
      final controller = await h.state.startPinnedPracticeSession(
        context: PracticeRecoveryContext.pinned(
          sessionId: 'cross-book',
          title: 'Cross book',
          shuffled: false,
          contentSnapshot: pin,
        ),
        view: view,
        pageSize: 1,
      );
      try {
        await controller.prepare();
        final seen = <String>[];
        for (var i = 0; i < ids.length; i++) {
          final word = controller.currentWord!;
          expect(word.id, ids[i]);
          expect(word.wordbookId, i == 1 ? other.wordbookId : pin.wordbookId);
          seen.add(word.entryUid!);
          await controller.submit(
            PracticeSessionSubmission(
              question: controller.question!,
              entry: word,
              remembered: i != 1,
              createdAt: DateTime.now(),
              recoveryView: view,
              contentSnapshotId: pin.id,
              questionType: 'flashcard',
            ),
          );
        }
        expect(seen[0], seen[2]);
        expect(seen[0], isNot(seen[1]));
        final result = await h.state.readPinnedPracticeOutcome(
          controller.checkpoint,
        );
        expect(result.reinforceCount, 1);
        final fork = await h.state.forkPinnedPracticeOutcome(
          controller.checkpoint,
          PinnedPracticeSubset.reinforce,
          requestId: 'fork',
        );
        final replay = await h.state.forkPinnedPracticeOutcome(
          controller.checkpoint,
          PinnedPracticeSubset.reinforce,
          requestId: 'fork',
        );
        expect(replay.toJson(), fork.toJson());
        expect(fork.scope, explicit);
        final page = await h.repository.readPracticeContent(
          fork.id,
          offset: 0,
          limit: 1,
        );
        expect(page.single.id, other.id);
        expect(page.single.wordbookId, other.wordbookId);
        await expectLater(
          capture(id: fork.id, ids: [other.id!], scope: explicit),
          throwsStateError,
        );
      } finally {
        await controller.close();
      }
      expect(h.sql.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test(
    'same request preserves first content after edits and store reopen',
    () async {
      final pin = await capture();
      h.edit(0, 'later alpha', 'later first', 1);
      final replay = LexiconPracticeContentStoreV2.capture(
        h.database.dbPath,
        pin.wordbookId,
        h.words.map((w) => w.id!).toList(),
        requestId: request,
      );
      expect(replay.toJson(), pin.toJson());
      final page = await h.repository.readPracticeContent(
        pin.id,
        offset: 0,
        limit: 1,
      );
      expect(page.single.word, 'alpha');
      final fresh = await capture(id: another);
      final updated = await h.repository.readPracticeContent(
        fresh.id,
        offset: 0,
        limit: 1,
      );
      expect(updated.single.word, 'later alpha');
      expect(count('v2_practice_content_snapshots'), 2);
    },
  );

  test('concurrent same request commits one immutable snapshot', () async {
    final results = await Future.wait(List.generate(4, (_) => capture()));
    expect(results.map((r) => r.id).toSet(), {request});
    expect(count('v2_practice_content_snapshots'), 1);
    expect(count('v2_practice_content_items'), 3);
  });

  test(
    'request rejects changed book, scope, count and late-batch order',
    () async {
      final ids = [
        ...List.filled(100, h.words[0].id!),
        h.words[1].id!,
        h.words[2].id!,
      ];
      final pin = await capture(ids: ids);
      await expectLater(capture(ids: ids, scope: explicit), throwsStateError);
      await expectLater(
        capture(ids: ids, book: h.database.getSpecialWordbook('task')!.id),
        throwsStateError,
      );
      await expectLater(capture(ids: ids.sublist(1)), throwsStateError);
      final reordered = [...ids]..setRange(100, 102, [ids[101], ids[100]]);
      await expectLater(capture(ids: reordered), throwsStateError);
      expect((await capture(ids: ids)).toJson(), pin.toJson());
      expect(count('v2_practice_content_snapshots'), 1);
      expect(count('v2_practice_content_items'), ids.length);
    },
  );

  test(
    'capture fault rolls back request and every prior batch before retry',
    () async {
      final ids = List.filled(201, h.words.first.id!);
      h.sql.execute('''
      CREATE TRIGGER fail_capture BEFORE INSERT ON v2_practice_content_items
      WHEN NEW.question_index=150 BEGIN SELECT RAISE(ABORT,'capture fault'); END;
    ''');
      await expectLater(
        capture(ids: ids, scope: explicit),
        throwsA(isA<SqliteException>()),
      );
      expect(count('v2_practice_content_snapshots'), 0);
      expect(count('v2_practice_content_items'), 0);
      h.sql.execute('DROP TRIGGER fail_capture');
      final pin = await capture(ids: ids, scope: explicit);
      expect(pin.length, 201);
      expect((await capture(ids: ids, scope: explicit)).id, request);
      expect(count('v2_practice_content_items'), 201);
    },
  );

  test('replay rejects truncated and surplus persisted queues', () async {
    await capture();
    h.sql.execute(
      'UPDATE v2_practice_content_items SET question_index=3 WHERE question_index=2',
    );
    await expectLater(capture(), throwsStateError);
    h.sql.execute(
      'UPDATE v2_practice_content_items SET question_index=2 WHERE question_index=3',
    );
    h.sql.execute('''
      INSERT INTO v2_practice_content_items
      SELECT snapshot_id,3,word_id,study_id,package_id,revision,ordinal,
        gloss_language,overlay_version,overlay_revision,overlay_event_id
      FROM v2_practice_content_items WHERE question_index=0;
    ''');
    await expectLater(capture(), throwsStateError);
    h.sql.execute(
      'DELETE FROM v2_practice_content_items WHERE question_index>=2',
    );
    await expectLater(capture(), throwsStateError);
  });

  test('scope metadata cannot be forged at registration or recovery', () async {
    final pin = await capture(scope: explicit);
    final context = PracticeRecoveryContext.pinned(
      sessionId: 'scope',
      title: 'Scope',
      shuffled: false,
      contentSnapshot: pin,
    );
    final forged = PracticeRecoveryContext.pinned(
      sessionId: 'forged',
      title: 'Scope',
      shuffled: false,
      contentSnapshot: LexiconPracticeContentSnapshotV2(
        pin.id,
        pin.wordbookId,
        pin.length,
      ),
    );
    await expectLater(
      h.state.preparePracticeRecovery(forged, view),
      throwsA(
        isA<PracticeWriterException>().having(
          (e) => e.toString(),
          'reason',
          contains('snapshot scope mismatch'),
        ),
      ),
    );
    await h.state.preparePracticeRecovery(context, view);
    h.sql.execute(
      "UPDATE v2_practice_content_snapshots SET scope_kind='wordbook' WHERE snapshot_id=?",
      [pin.id],
    );
    await expectLater(
      h.state.readPinnedPracticeRecovery('scope'),
      throwsA(
        isA<PracticeWriterException>().having(
          (e) => e.toString(),
          'reason',
          contains('ledger scope mismatch'),
        ),
      ),
    );
    expect(count('practice_sessions'), 1);
  });

  test(
    're-registering a pinned session checks its entire durable queue',
    () async {
      final saved = await h.pin();
      Future<void> registerAgain() => h.state.preparePracticeRecovery(
        PracticeRecoveryContext.fromDefinition(saved.context.definition),
        saved.view,
      );
      final session = h.sql.select('SELECT queue_json FROM practice_sessions');
      final raw = session.single['queue_json'] as String;
      await registerAgain();

      // Recovery accepts equivalent JSON. Registration checks exact bytes.
      h.sql.execute('UPDATE practice_sessions SET queue_json=?', [' $raw']);
      expect(
        (await h.state.readPinnedPracticeRecovery(saved.sessionId)).cursor,
        0,
      );
      await expectLater(
        registerAgain(),
        throwsA(
          isA<PracticeWriterException>().having(
            (error) => error.message,
            'reason',
            contains('Session identity reused'),
          ),
        ),
      );
      h.sql.execute('UPDATE practice_sessions SET queue_json=?', [raw]);

      // An edit from another connection away from the active question must
      // still fail, even after an earlier successful recovery/registration.
      h.sql.execute(
        'UPDATE practice_session_queue SET word_id=? WHERE session_id=? AND question_index=?',
        [h.words.first.id, saved.sessionId, saved.contentSnapshot.length - 1],
      );
      await expectLater(
        registerAgain(),
        throwsA(
          isA<PracticeWriterException>().having(
            (error) => error.message,
            'reason',
            contains('Pinned recovery queue mismatch'),
          ),
        ),
      );
      expect(count('practice_answer_receipts'), 0);
    },
  );

  test('matching identity order still requires dense integer positions', () async {
    final id = h.words.first.id!;
    final saved = await h.pin(ids: [id, id, id]);
    // Keep both sequence lengths, bounds and word IDs unchanged. The
    // matching fractional index must not stand in for position one.
    h.sql.execute(
      'UPDATE practice_session_queue SET question_index=1.5 WHERE session_id=? AND question_index=1',
      [saved.sessionId],
    );
    h.sql.execute(
      'UPDATE v2_practice_content_items SET question_index=1.5 WHERE snapshot_id=? AND question_index=1',
      [saved.contentSnapshot.id],
    );
    await expectLater(
      h.state.readPinnedPracticeRecovery(saved.sessionId),
      throwsA(
        isA<PracticeWriterException>().having(
          (error) => error.message,
          'reason',
          contains('Pinned recovery queue mismatch'),
        ),
      ),
    );
    expect(count('practice_answer_receipts'), 0);
  });

  test(
    'schema one upgrade preserves existing definitions and content',
    () async {
      final saved = await h.pin();
      final original = saved.context.definition;
      await h.state.closePracticePersistence();
      restoreSchemaOne();
      final store = LexiconPracticeContentStoreV2(
        h.database.isolatedConnection,
      );
      expect(
        h.sql
            .select('SELECT version FROM v2_practice_content_meta')
            .single['version'],
        2,
      );
      expect(
        store.snapshot(saved.contentSnapshot.id).toJson(),
        saved.contentSnapshot.toJson(),
      );
      final reopened = await h.state.readPinnedPracticeRecovery(
        saved.sessionId,
      );
      expect(reopened.context.definition, original);
      expect(reopened.contentSnapshot.scope, PracticeContentScopeV2.wordbook);
      final page = await h.repository.readPracticeContent(
        saved.contentSnapshot.id,
        offset: 0,
        limit: 1,
      );
      expect(page.single.word, 'alpha');
      await expectLater(
        capture(id: saved.contentSnapshot.id),
        throwsStateError,
      );
      expect((await capture()).id, request);
      expect(h.sql.select('PRAGMA user_version').single['user_version'], 10);
      expect(h.sql.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test(
    'failed schema upgrade is atomic and unsupported version stays rejected',
    () async {
      restoreSchemaOne();
      h.sql.execute(
        'CREATE INDEX v2_practice_capture_request ON v2_practice_content_snapshots(created_at)',
      );
      expect(
        () => LexiconPracticeContentStoreV2(h.database.isolatedConnection),
        throwsA(isA<SqliteException>()),
      );
      expect(
        h.sql
            .select('SELECT version FROM v2_practice_content_meta')
            .single['version'],
        1,
      );
      expect(
        h.sql
            .select('PRAGMA table_info(v2_practice_content_snapshots)')
            .map((r) => r['name']),
        isNot(contains('scope_kind')),
      );
      h.sql.execute('DROP INDEX v2_practice_capture_request');
      LexiconPracticeContentStoreV2(h.database.isolatedConnection);
      h.sql.execute('UPDATE v2_practice_content_meta SET version=99');
      expect(
        () => LexiconPracticeContentStoreV2(h.database.isolatedConnection),
        throwsStateError,
      );
      expect(
        h.sql
            .select('SELECT version FROM v2_practice_content_meta')
            .single['version'],
        99,
      );
    },
  );

  test(
    'invalid request and unknown scope metadata fail before publishing',
    () async {
      await expectLater(capture(id: 'not-a-uuid'), throwsFormatException);
      final meta = LexiconPracticeContentSnapshotV2(
        request,
        h.words.first.wordbookId,
        3,
      ).toJson();
      for (final scope in ['wordbook', 'all', null, 1]) {
        expect(
          () => LexiconPracticeContentSnapshotV2.fromJson({
            ...meta,
            'scope': scope,
          }),
          throwsFormatException,
        );
      }
      expect(
        () =>
            LexiconPracticeContentSnapshotV2.fromJson({...meta, 'extra': true}),
        throwsFormatException,
      );
      await expectLater(
        capture(ids: [999999], scope: explicit),
        throwsStateError,
      );
      expect(count('v2_practice_content_snapshots'), 0);
    },
  );
}

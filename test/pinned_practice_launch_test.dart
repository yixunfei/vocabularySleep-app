import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/pinned_practice_launch_cursor.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_writer.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'test_support/pinned_practice_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PinnedPracticeUiHarness h;
  final view = PracticeSessionPreferences.defaults.toJsonMap();
  const first = PinnedPracticeLaunchCursor(expectedCursor: 0, startIndex: 0);
  setUp(() async {
    h = PinnedPracticeUiHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());

  Map<String, dynamic> dashboard() =>
      jsonDecode(h.database.getSetting('practiceDashboard') ?? '{}')
          as Map<String, dynamic>;
  int cursor() => (dashboard()['launchCursors'] as Map?)?['batch'] as int? ?? 0;
  int count(String table) =>
      h.sql.select('SELECT count(*) AS n FROM $table').single['n'] as int;
  Future<PracticeRecoveryContext> context({
    String id = 'launch',
    bool rotation = true,
    int size = 2,
    int advance = 2,
  }) async {
    final pin = await h.state.capturePinnedPracticeContent(
      wordbookId: h.words.first.wordbookId,
      orderedIds: h.words.take(2).map((w) => w.id!).toList(),
    );
    return PracticeRecoveryContext.pinned(
      sessionId: id,
      title: 'Launch',
      contentSnapshot: pin,
      rotationKey: rotation ? 'batch' : null,
      rotationSource: rotation ? PracticeRoundSource.wholeWordbook.name : null,
      rotationSourceCount: rotation ? 3 : null,
      rotationBatchSize: rotation ? size : null,
      rotationCursorAdvance: rotation ? advance : null,
    );
  }

  Future<void> launch(
    PracticeRecoveryContext ctx, {
    PinnedPracticeLaunchCursor? rotation = first,
    bool Function()? isCurrent,
  }) async {
    await h.state.launchPinnedPracticeSession(
      context: ctx,
      view: view,
      rotation: rotation,
      isCurrent: isCurrent,
    );
  }

  Matcher writerFailure(String reason) => throwsA(
    isA<PracticeWriterException>().having(
      (e) => e.message,
      'reason',
      contains(reason),
    ),
  );
  int projectedCursor() => h.state
      .previewPinnedPracticeLaunchCursor(
        cursorKey: 'batch',
        sourceWords: h.words,
        startMode: PracticeRoundStartMode.resumeCursor,
      )
      .expectedCursor;

  test(
    'launch atomically registers and publishes before deferred preferences',
    () async {
      final ctx = await context();
      final preview = h.state.previewPinnedPracticeLaunchCursor(
        cursorKey: 'batch',
        sourceWords: h.words,
        startMode: PracticeRoundStartMode.fromStart,
      );
      expect(preview.toJson(), first.toJson());
      final pending = launch(ctx, rotation: preview);
      h.state.updatePracticeSessionPreferences(showHintsByDefault: false);
      await pending;
      expect(cursor(), 2);
      expect(projectedCursor(), 2);
      expect((dashboard()['sessionPrefs'] as Map)['showHintsByDefault'], false);
      expect(count('practice_sessions'), 1);
      expect(count('practice_session_queue'), 2);
      expect(count('v2_practice_launches'), 1);
      expect((await h.state.readPinnedPracticeRecovery('launch')).cursor, 0);
    },
  );

  for (final table in [
    'practice_session_recovery',
    'settings',
    'v2_practice_launches',
  ]) {
    test(
      '$table write failure rolls back all launch effects and can retry',
      () async {
        final ctx = await context();
        await h.state.listPracticeRecovery();
        final before = h.database.getSetting('practiceDashboard');
        h.sql.execute('''
        CREATE TRIGGER fail_launch BEFORE INSERT ON $table
        ${table == 'settings' ? "WHEN NEW.key='practiceDashboard'" : ''}
        BEGIN SELECT RAISE(ABORT,'launch fault'); END;
      ''');
        await expectLater(launch(ctx), writerFailure('launch fault'));
        expect(h.database.getSetting('practiceDashboard'), before);
        expect(projectedCursor(), 0);
        for (final name in [
          'practice_sessions',
          'practice_session_queue',
          'practice_session_recovery',
          'v2_practice_session_content',
          'v2_practice_launches',
        ]) {
          expect(count(name), 0, reason: name);
        }
        h.sql.execute('DROP TRIGGER fail_launch');
        await launch(ctx);
        expect(cursor(), 2);
        expect(count('v2_practice_launches'), 1);
        expect(h.sql.select('PRAGMA foreign_key_check'), isEmpty);
      },
    );
  }

  test(
    'replay after reopen and later launch never rewinds or advances twice',
    () async {
      final a = await context(id: 'a');
      await launch(a);
      final b = await context(id: 'b');
      await launch(
        b,
        rotation: const PinnedPracticeLaunchCursor(
          expectedCursor: 2,
          startIndex: 2,
        ),
      );
      expect(cursor(), 1);
      await h.state.closePracticePersistence();
      // Simulate a lost acknowledgement by retrying the already committed request.
      await launch(a);
      expect(cursor(), 1);
      expect(projectedCursor(), 1);
      expect(count('v2_practice_launches'), 2);
    },
  );

  test(
    'launch replay returns the progressed checkpoint without resetting view',
    () async {
      final ctx = await context();
      await launch(ctx);
      final controller = await h.state.openPinnedPracticeSession(ctx.sessionId);
      try {
        await controller.prepare();
        await controller.submit(
          PracticeSessionSubmission(
            question: controller.question!,
            entry: controller.currentWord!,
            remembered: true,
            createdAt: DateTime.now(),
            recoveryView: {...view, 'showHintsByDefault': false},
            contentSnapshotId: ctx.contentSnapshot!.id,
          ),
        );
        final replay = await h.state.launchPinnedPracticeSession(
          context: ctx,
          view: view,
          rotation: first,
        );
        expect(replay.cursor, 1);
        expect(replay.view['showHintsByDefault'], false);
        expect(cursor(), 2);
        expect(count('practice_answer_receipts'), 1);
      } finally {
        await controller.close();
      }
    },
  );

  test('stale cursor cannot register a competing batch', () async {
    final a = await context(id: 'a');
    final b = await context(id: 'b');
    final results = await Future.wait([
      launch(a).then<Object?>((_) => null, onError: (Object e) => e),
      launch(b).then<Object?>((_) => null, onError: (Object e) => e),
    ]);
    expect(results.where((r) => r == null), hasLength(1));
    expect(
      results.whereType<PracticeWriterException>().single.message,
      contains('Stale pinned launch cursor'),
    );
    expect(cursor(), 2);
    expect(count('practice_sessions'), 1);
  });

  test(
    'launch identity rejects changed parameters and unrelated registrations',
    () async {
      final ctx = await context();
      await launch(ctx);
      await expectLater(
        launch(
          ctx,
          rotation: const PinnedPracticeLaunchCursor(
            expectedCursor: 0,
            startIndex: 1,
          ),
        ),
        writerFailure('identity changed'),
      );
      final changed = PracticeRecoveryContext.fromDefinition(
        jsonEncode({...jsonDecode(ctx.definition) as Map, 'title': 'Changed'}),
      );
      await expectLater(launch(changed), writerFailure('identity changed'));
      await launch(ctx);
      final prior = await context(id: 'registered');
      await h.state.preparePracticeRecovery(prior, view);
      await expectLater(
        launch(prior),
        writerFailure('not a new pinned launch'),
      );
      expect(cursor(), 2);
      expect(count('v2_practice_launches'), 1);
    },
  );

  test(
    'source invalidation is checked after waiting for an earlier launch',
    () async {
      final a = await context(id: 'a');
      final b = await context(id: 'b');
      var current = true;
      var checks = 0;
      final firstLaunch = launch(a);
      final secondLaunch = launch(
        b,
        rotation: const PinnedPracticeLaunchCursor(
          expectedCursor: 2,
          startIndex: 2,
        ),
        isCurrent: () {
          checks++;
          return current;
        },
      );
      final failure = expectLater(secondLaunch, throwsStateError);
      current = false;
      await firstLaunch;
      await failure;
      expect(checks, 1);
      expect(cursor(), 2);
      expect(count('practice_sessions'), 1);
    },
  );

  test(
    'explicit launch never changes the dashboard or requires a rotation',
    () async {
      final ctx = await context(rotation: false);
      final before = h.database.getSetting('practiceDashboard');
      await launch(ctx, rotation: null);
      await launch(ctx, rotation: null);
      expect(h.database.getSetting('practiceDashboard'), before);
      expect(count('v2_practice_launches'), 1);
      await expectLater(launch(ctx), writerFailure('identity changed'));
    },
  );

  test(
    'anchor start uses its index but still compares persisted cursor',
    () async {
      final ctx = await context(advance: 1);
      final preview = h.state.previewPinnedPracticeLaunchCursor(
        cursorKey: 'batch',
        sourceWords: h.words,
        startMode: PracticeRoundStartMode.currentWord,
        anchorWord: h.words[1],
      );
      expect(preview.expectedCursor, 0);
      expect(preview.startIndex, 1);
      await launch(ctx, rotation: preview);
      expect(cursor(), 2);
    },
  );

  test(
    'malformed rotation and mismatched batch fail without new sessions',
    () async {
      final ctx = await context();
      for (final rotation in [
        null,
        const PinnedPracticeLaunchCursor(expectedCursor: -1, startIndex: 0),
        const PinnedPracticeLaunchCursor(expectedCursor: 0, startIndex: -1),
        const PinnedPracticeLaunchCursor(expectedCursor: 0, startIndex: 3),
      ]) {
        await expectLater(
          launch(ctx, rotation: rotation),
          writerFailure('launch'),
        );
      }
      await expectLater(
        launch(await context(id: 'bad-size', size: 1)),
        writerFailure('Invalid pinned rotation'),
      );
      expect(count('practice_sessions'), 0);
      expect(cursor(), 0);
    },
  );
}

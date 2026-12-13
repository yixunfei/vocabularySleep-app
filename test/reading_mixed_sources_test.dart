import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/core/module_system/module_id.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/practice_pinned_recovery_checkpoint.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_launch_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_page.dart';

import 'support/reading_mixed_sources_fixture.dart';
import 'test_support/pinned_practice_ui_harness.dart';

const _firstLabel = 'Original round 1 · $mixedOriginalTitle · 1 words';
const _secondLabel = 'Original round 2 · $mixedOriginalTitle · 1 words';
const _currentLabel = 'Current word entries · 1 words';
const _unavailable =
    'These words are unavailable for practice. Use the reading self-check or select them again.';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppI18nCatalog.loadFromAssets);

  testWidgets('every usable source can launch its exact marked question', (
    tester,
  ) async {
    final (harness, seed) = await _mount(tester);
    final sql = harness.sql;
    final sessions = sql.select('SELECT * FROM practice_sessions');
    final receipts = sql.select('SELECT * FROM practice_answer_receipts');
    final events = sql.select('SELECT * FROM word_memory_events');
    final preview = _SourcePreview(tester, harness);
    await preview.show();
    await preview.choose(_secondLabel);
    await preview.tap(find.text('Cancel'));
    expect(sql.select('SELECT * FROM practice_sessions'), sessions);

    for (final (label, position, original) in [
      (_secondLabel, 2, seed.second),
      (_currentLabel, 1, null),
      (_firstLabel, 0, seed.first),
    ]) {
      await preview.show();
      await preview.choose(label);
      await preview.tap(preview.open);
      final replay = tester
          .widget<PracticeSessionPage>(find.byType(PracticeSessionPage))
          .pinnedSession!;
      expect(replay.cursor, 0);
      expect(replay.status, 'paused');
      expect(replay.contentSnapshot.length, 1);
      final words = await tester.runAsync(
        () => harness.repository.readPracticeContentPositions(
          replay.contentSnapshot.id,
          [0],
        ),
      );
      expect(words!.single.id, seed.material.targets[position].wordId);
      expect(
        words.single.stableIdentityKey,
        seed.material.targets[position].identity,
      );
      if (original != null) {
        final fork = sql.select(
          'SELECT * FROM study_reading_practice_fork_v1 WHERE request_id=?',
          [replay.sessionId],
        ).single;
        expect(fork['source_session_id'], original.sessionId);
        expect(fork['source_snapshot_id'], original.contentSnapshot.id);
        expect(jsonDecode(fork['positions'] as String), [
          seed.material.targets[position].pinned!.position,
        ]);
        expect(replay.view, original.view);
      } else {
        expect(harness.repository.captureRequests.last.$2, [
          seed.material.targets[position].wordId,
        ]);
        expect(
          sql.select(
            'SELECT * FROM study_reading_practice_fork_v1 WHERE request_id=?',
            [replay.sessionId],
          ),
          isEmpty,
        );
      }
      expect(
        sql.select(
          'SELECT status FROM practice_session_recovery WHERE session_id=?',
          [replay.sessionId],
        ).single['status'],
        'active',
      );
      await harness.drive(tester, tester.binding.handlePopRoute, settle: false);
      await harness.settlePinned(tester);
      expect(find.byType(ReadingReaderPage), findsOneWidget);
    }
    expect(
      sql.select('SELECT * FROM practice_sessions'),
      hasLength(sessions.length + 3),
    );
    expect(sql.select('SELECT * FROM practice_answer_receipts'), receipts);
    expect(sql.select('SELECT * FROM word_memory_events'), events);
    final saved = harness.database.readingLibrary.load(seed.material.id)!;
    expect(saved.progress.unfamiliar, {0, 1, 2, 3});
    expect(saved.material.encode(), seed.material.encode());
    await harness.disposeUi(tester);
  });

  for (final leave in [true, false]) {
    testWidgets(
      leave
          ? 'leaving at current reading launch keeps the unopened session paused'
          : 'losing the current reading source before opening keeps the session paused',
      (tester) async {
        final (harness, seed) = await _mount(tester);
        final sql = harness.sql;
        final receipts = sql.select('SELECT * FROM practice_answer_receipts');
        final events = sql.select('SELECT * FROM word_memory_events');
        final preview = _SourcePreview(tester, harness);
        await preview.show();
        await preview.choose(_currentLabel);
        String? sessionId;
        String? publishedStatus;
        void interruptAfterCommit() {
          if (sessionId != null) return;
          final next = sql.select(
            'SELECT session_id,status FROM practice_session_recovery '
            'WHERE session_id NOT IN (?,?)',
            [seed.first.sessionId, seed.second.sessionId],
          ).singleOrNull;
          if (next == null) return;
          sessionId = next['session_id'] as String;
          publishedStatus = next['status'] as String;
          if (leave) {
            Navigator.of(
              tester.element(find.byType(PracticeSessionLaunchPage)),
            ).pop();
          } else {
            harness.state.setModuleEnabled(ModuleIds.studyReading, false);
          }
        }

        final revision = harness.state.practiceRevisionListenable;
        revision.addListener(interruptAfterCommit);
        try {
          await preview.tap(preview.open);
        } finally {
          revision.removeListener(interruptAfterCommit);
        }
        expect(sessionId, isNotNull);
        expect(publishedStatus, 'paused');
        expect(find.byType(PracticeSessionPage), findsNothing);
        if (!leave) expect(find.text(_unavailable), findsOneWidget);
        final saved = (await tester.runAsync(
          () => harness.state.readPinnedPracticeRecovery(sessionId!),
        ))!;
        expect(saved.status, 'paused');
        expect(saved.cursor, 0);
        expect(saved.contentSnapshot.length, 1);
        final words = (await tester.runAsync(
          () => harness.repository.readPracticeContentPositions(
            saved.contentSnapshot.id,
            [0],
          ),
        ))!;
        expect(words.single.id, seed.material.targets[1].wordId);
        if (leave) {
          final statuses = await tester.runAsync(() async {
            Future<PracticePinnedRecoveryCheckpoint> retry() =>
                harness.state.launchCurrentReadingPractice(
                  targets: [seed.material.targets[1]],
                  wordbookId: saved.contentSnapshot.wordbookId,
                  title: saved.context.title,
                  requestId: saved.sessionId,
                  view: saved.view,
                  isCurrent: () => true,
                );
            final paused = await retry();
            await harness.state.setPracticeRecoveryStatus(
              saved.sessionId,
              'active',
            );
            final active = await retry();
            expect(paused.contentSnapshot.id, saved.contentSnapshot.id);
            expect(active.contentSnapshot.id, saved.contentSnapshot.id);
            return [paused.status, active.status];
          });
          expect(statuses, ['paused', 'active']);
        }
        expect(sql.select('SELECT * FROM practice_answer_receipts'), receipts);
        expect(sql.select('SELECT * FROM word_memory_events'), events);
        expect(
          harness.database.readingLibrary
              .load(seed.material.id)!
              .progress
              .unfamiliar,
          {0, 1, 2, 3},
        );
        await harness.disposeUi(tester);
      },
    );
  }

  testWidgets('a source abandoned after selection does not affect other groups', (
    tester,
  ) async {
    final (harness, seed) = await _mount(tester);
    final sql = harness.sql;
    final sessions = sql.select('SELECT * FROM practice_sessions');
    final receipts = sql.select('SELECT * FROM practice_answer_receipts');
    final events = sql.select('SELECT * FROM word_memory_events');
    final preview = _SourcePreview(tester, harness);
    await preview.show();
    await preview.choose(_secondLabel);
    await tester.runAsync(
      () => harness.state.setPracticeRecoveryStatus(
        seed.second.sessionId,
        'abandoned',
      ),
    );
    await preview.tap(preview.open);
    expect(find.byType(PracticeSessionPage), findsNothing);
    expect(find.text(_unavailable), findsOneWidget);
    expect(sql.select('SELECT * FROM practice_sessions'), sessions);
    expect(
      sql.select(
        "SELECT 1 FROM sqlite_schema WHERE name='study_reading_practice_fork_v1'",
      ),
      isEmpty,
    );
    await preview.show(labels: [_firstLabel, _currentLabel]);
    expect(
      find.descendant(of: preview.dialog, matching: find.text(_secondLabel)),
      findsNothing,
    );
    expect(
      find.descendant(
        of: preview.dialog,
        matching: find.textContaining('gamma · third'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(RadioListTile<int>),
        matching: find.textContaining('gamma · third'),
      ),
      findsNothing,
    );
    await preview.tap(find.text('Cancel'));
    expect(sql.select('SELECT * FROM practice_answer_receipts'), receipts);
    expect(sql.select('SELECT * FROM word_memory_events'), events);
    expect(
      (await tester.runAsync(
        () => harness.state.readPinnedPracticeRecovery(seed.first.sessionId),
      ))!.status,
      'paused',
    );
    await harness.disposeUi(tester);
  });
}

Future<(PinnedPracticeUiHarness, MixedReadingSources)> _mount(
  WidgetTester tester,
) async {
  FlutterSecureStorage.setMockInitialValues({});
  final harness = PinnedPracticeUiHarness();
  final saved = (await tester.runAsync(() async {
    await harness.setUp();
    addTearDown(harness.tearDown);
    await harness.state.init();
    return seedMixedReadingSources(harness.state, harness.words);
  }))!;
  tester.view.physicalSize = const Size(375, 667);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await harness.mount(
    tester,
    ReadingReaderPage(
      reading: harness.database.readingLibrary.load(saved.material.id)!,
    ),
    textScale: 1.4,
  );
  return (harness, saved);
}

class _SourcePreview {
  _SourcePreview(this.tester, this.harness);

  final WidgetTester tester;
  final PinnedPracticeUiHarness harness;
  Finder get dialog => find.byType(AlertDialog);
  Finder get open => find.widgetWithText(FilledButton, 'Open practice');

  Future<void> show({
    List<String> labels = const [_firstLabel, _currentLabel, _secondLabel],
  }) async {
    await tap(find.text('Practice marked words'));
    expect(find.text('Choose a practice source'), findsOneWidget);
    expect(find.byType(RadioListTile<int>), findsNWidgets(labels.length));
    expect(tester.widget<FilledButton>(open).onPressed, isNull);
    for (final label in labels) {
      expect(find.widgetWithText(RadioListTile<int>, label), findsOneWidget);
    }
    expect(find.text(_unavailable), findsOneWidget);
    expect(find.text('outdated · removed meaning'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(RadioListTile<int>),
        matching: find.text('outdated · removed meaning'),
      ),
      findsNothing,
    );
  }

  Future<void> choose(String label) async {
    final tile = find.widgetWithText(RadioListTile<int>, label);
    await tap(tile);
    expect(
      tester.widget<RadioGroup<int>>(find.byType(RadioGroup<int>)).groupValue,
      tester.widget<RadioListTile<int>>(tile).value,
    );
    expect(find.text('Practice preview · 1 words'), findsOneWidget);
    expect(tester.widget<FilledButton>(open).onPressed, isNotNull);
  }

  Future<void> tap(Finder finder) async {
    await harness.tap(tester, finder, settle: false);
    await harness.settlePinned(tester);
  }
}

import 'dart:io';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/models/pinned_practice_outcome.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_presentation_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_rollback_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_recovery_page.dart';
import 'package:vocabulary_sleep_app/src/services/learning/pinned_practice_session_controller.dart';
import 'test_support/rollback_practice_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RollbackPracticeHarness h;
  PinnedPracticeSessionController? controller;
  setUp(() async {
    h = RollbackPracticeHarness();
    await h.setUp();
  });
  tearDown(() async {
    await controller?.close();
    controller = null;
    await h.tearDown();
  });

  PracticeSessionSubmission answer({
    bool remembered = true,
    bool task = false,
  }) => PracticeSessionSubmission(
    question: controller!.question!,
    entry: controller!.currentWord!,
    remembered: remembered,
    addToTask: task,
    createdAt: DateTime(2026, 11, 13),
    contentSnapshotId: controller!.checkpoint.contentSnapshot.id,
    recoveryView: h.view,
  );

  test(
    'AppState resumes original content, consumes tasks, reports and forks after rollback',
    () async {
      expect(h.state.supportsPinnedPracticeContent, true);
      final current = h.repository.getWordsLiteByIds(h.book, [
        h.words[1].id!,
      ]).single;
      expect((await h.repository.hydrateWordEntry(current))!.word, 'live beta');
      controller = await h.state.openPinnedPracticeSession(
        'saved',
        pageSize: 1,
      );
      await controller!.resume();
      expect(controller!.currentWord!.word, 'beta');
      expect(controller!.currentWord!.displayMeaning, 'second');
      expect(controller!.cachedEntryCount, 1);
      final receipt = await h.state.readPinnedPracticeAnswers(
        controller!.checkpoint,
      );
      expect(receipt.single.payload, h.firstReceipt);
      final question = await h.state.preparePinnedPracticeQuestion(
        controller!.checkpoint,
        PracticeQuestionType.meaningChoice,
      );
      expect(question.resolved, PracticeQuestionType.meaningChoice);
      expect(question.options.toSet(), {'first', 'second', 'third'});
      await controller!.submit(answer(remembered: false, task: true));
      final taskBook = h.database.getSpecialWordbook('task')!.id;
      expect(h.database.getWordsLite(taskBook).single.id, h.words[1].id);
      expect(h.sql.select('SELECT * FROM practice_task_outbox'), isEmpty);
      await controller!.pause();
      await controller!.close();
      controller = null;
      await h.rebuildState();
      controller = await h.state.openPinnedPracticeSession(
        'saved',
        pageSize: 1,
      );
      await controller!.resume();
      expect(controller!.checkpoint.cursor, 2);
      while (controller!.canSubmit) {
        await controller!.submit(answer());
      }
      expect(controller!.checkpoint.status, 'completed');
      final outcome = await h.state.readPinnedPracticeOutcome(
        controller!.checkpoint,
      );
      expect(outcome.uniqueCount, 3);
      expect(outcome.rememberedCount, 2);
      final entries = await h.state.readPinnedPracticeOutcomeEntries(
        controller!.checkpoint,
        PinnedPracticeSubset.all,
      );
      expect(entries.map((w) => w.word), ['alpha', 'beta', 'gamma', 'alpha']);
      final checkpoint = controller!.checkpoint;
      final targets = [
        for (final position in [1, 2])
          h.state
              .studySensesForEntry(entries[position])
              .single
              .withPinned(
                checkpoint.sessionId,
                checkpoint.contentSnapshot.id,
                position,
              ),
      ];
      expect(await h.state.resolveReadingPracticeWord(targets.first), isNull);
      final readingReplay = await h.state.launchFrozenReadingPractice(
        targets: [targets.last],
        title: 'Reading replay after rollback',
        requestId: '14b51a36-cef0-4375-9a8a-f0fafc41b4b3',
        isCurrent: () => true,
      );
      expect(readingReplay.cursor, 0);
      expect(readingReplay.contentSnapshot.length, 1);
      final replayWords = await h.repository.readPracticeContentPositions(
        readingReplay.contentSnapshot.id,
        [0],
      );
      expect(replayWords.single.stableIdentityKey, targets.last.identity);
      expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(4));
      final fork = await h.state.forkPinnedPracticeOutcome(
        controller!.checkpoint,
        PinnedPracticeSubset.reinforce,
        requestId: 'rollback-again',
      );
      await controller!.close();
      controller = await h.state.startPinnedPracticeSession(
        context: PracticeRecoveryContext.pinned(
          sessionId: 'again',
          title: 'Again',
          contentSnapshot: fork,
        ),
        view: h.view,
      );
      await controller!.resume();
      expect(controller!.currentWord!.word, 'beta');
      await controller!.submit(answer());
      expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(5));
    },
  );

  test(
    'history positions preserve duplicates and mixed modes across presentation revisions',
    () async {
      final words = await h.repository.readPracticeContentPositions(
        h.snapshot.id,
        [3, 1, 0],
      );
      expect(words.map((w) => w.word), ['alpha', 'beta', 'alpha']);
      final resolved = <PracticeQuestionType>[];
      for (var i = 0; i < 3; i++) {
        final question = await h.repository.preparePracticeQuestion(
          h.snapshot.id,
          i,
          PracticeQuestionType.mixed,
        );
        resolved.add(question.resolved);
      }
      expect(resolved, [
        PracticeQuestionType.flashcard,
        PracticeQuestionType.meaningChoice,
        PracticeQuestionType.spelling,
      ]);
      h.revision = 'updated-presentation';
      expect(
        (await h.repository.preparePracticeQuestion(
          h.snapshot.id,
          1,
          PracticeQuestionType.meaningChoice,
        )).word.word,
        'beta',
      );
      await expectLater(
        h.repository.readPracticeContent(h.snapshot.id, offset: 0, limit: 61),
        throwsArgumentError,
      );
    },
  );

  test(
    'wrong application binding is refused before creating a repository',
    () async {
      final other = await AppDatabaseService.createIsolated(
        p.join(h.temp.path, 'other.sqlite'),
      );
      try {
        await expectLater(
          LexiconRollbackWordbookRepositoryV2.open(
            other,
            h.directory,
            presentation: () => const LexiconPresentationV2(
              revision: 'test',
              fieldLabel: RollbackPracticeHarness.label,
            ),
          ),
          throwsStateError,
        );
      } finally {
        other.dispose();
      }
    },
  );

  test(
    'close rejects queued reads and question preparation and remains idempotent',
    () async {
      final pending = List.generate(
        8,
        (_) => h.repository.readPracticeContent(
          h.snapshot.id,
          offset: 0,
          limit: 1,
        ),
      );
      final expectations = pending
          .map((f) => expectLater(f, throwsStateError))
          .toList();
      await expectLater(
        h.repository.readPracticeContent(h.snapshot.id, offset: 0, limit: 1),
        throwsStateError,
      );
      final closing = h.repository.close();
      await Future.wait(expectations);
      await closing;
      await h.repository.close();
      await expectLater(
        h.repository.preparePracticeQuestion(
          h.snapshot.id,
          0,
          PracticeQuestionType.mixed,
        ),
        throwsStateError,
      );
    },
  );

  test(
    'a damaged frozen mapping fails without advancing the original receipt',
    () async {
      h.sql.execute(
        'UPDATE lexicon_rollback_practice_positions SET frozen_question_index=0 WHERE question_index=1',
      );
      controller = await h.state.openPinnedPracticeSession('saved');
      await expectLater(controller!.resume(), throwsStateError);
      expect(controller!.phase, PinnedPracticePhase.failed);
      expect(controller!.checkpoint.cursor, 1);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      h.sql.execute(
        'UPDATE lexicon_rollback_practice_positions SET frozen_question_index=1 WHERE question_index=1',
      );
      await controller!.resume();
      expect(controller!.currentWord!.word, 'beta');
    },
  );

  test('candidate pool failure stays retryable without partial choices', () async {
    h.sql.execute(
      'UPDATE lexicon_rollback_practice_positions SET frozen_question_index=0 WHERE question_index=2',
    );
    await expectLater(
      h.repository.preparePracticeQuestion(
        h.snapshot.id,
        1,
        PracticeQuestionType.meaningChoice,
      ),
      throwsStateError,
    );
    h.sql.execute(
      'UPDATE lexicon_rollback_practice_positions SET frozen_question_index=2 WHERE question_index=2',
    );
    final question = await h.repository.preparePracticeQuestion(
      h.snapshot.id,
      1,
      PracticeQuestionType.meaningChoice,
    );
    expect(question.options.toSet(), {'first', 'second', 'third'});
  });

  test('frozen file tampering prevents a new adapter from opening', () async {
    await h.repository.close();
    final file = File(p.join(h.directory, 'practice.sqlite'));
    await file.writeAsBytes([0], mode: FileMode.append);
    await expectLater(
      LexiconRollbackWordbookRepositoryV2.open(
        h.database,
        h.directory,
        presentation: () => const LexiconPresentationV2(
          revision: 'test',
          fieldLabel: RollbackPracticeHarness.label,
        ),
      ),
      throwsStateError,
    );
  });

  testWidgets(
    'recovery page opens rollback history and persists the next real answer',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await h.mount(tester, const PracticeRecoveryPage());
      await h.tap(
        tester,
        find.byKey(const ValueKey('practice-recovery-resume-saved')),
        settle: false,
      );
      await tester.runAsync(() async {
        for (var i = 0; i < 50; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump(const Duration(milliseconds: 100));
          if (find
              .widgetWithText(FilledButton, 'Remembered')
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }
      });
      expect(find.text('beta'), findsWidgets);
      expect(find.text('live beta'), findsNothing);
      await h.tap(
        tester,
        find.widgetWithText(FilledButton, 'Remembered'),
        settle: false,
      );
      await tester.runAsync(() async {
        await h.state.waitForPracticeSubmission();
        await Future<void>.delayed(const Duration(milliseconds: 40));
        await tester.pump();
      });
      final checkpoint = (await tester.runAsync(
        () => h.state.readPinnedPracticeRecovery('saved'),
      ))!;
      expect(checkpoint.cursor, 2);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(2),
      );
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );
}

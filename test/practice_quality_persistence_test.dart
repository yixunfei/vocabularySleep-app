import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/repositories/native_practice_session_ledger.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_writer_ownership.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/practice_quality_controls.dart';
import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  setUp(() async {
    h = PracticeRecoveryHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());
  Map receipt(int index) =>
      jsonDecode(
            h.sql.select(
                  'SELECT payload FROM practice_answer_receipts WHERE question_index=?',
                  [index],
                ).single['payload']
                as String,
          )
          as Map;
  Future<void> begin(List<dynamic> queue) => h.state.preparePracticeRecovery(
    PracticeRecoveryContext(
      sessionId: 'quality',
      title: 'Quality',
      words: queue.cast(),
    ),
    PracticeRecoveryHarness.preferences.toJsonMap(),
  );
  PracticeSessionSubmission input(
    int index,
    AnswerQuality q, {
    String decision = 'none',
    bool? correct,
  }) => PracticeSessionSubmission(
    question: PracticeQuestionIdentity(sessionId: 'quality', index: index),
    entry: h.words.first,
    remembered: q.isRemembered,
    quality: q,
    objectiveCorrect: correct,
    questionType: correct == null ? 'flashcard' : 'spelling',
    adviceDecision: decision,
    suggestedReason: decision == 'none' ? null : 'spelling',
    weakReasonIds: q.isRemembered ? [] : ['spelling'],
    createdAt: DateTime(2026, 10, 31, 14),
  );

  test(
    'four persisted ratings, independent objective counters and history survive a database reopen',
    () async {
      final queue = List.filled(4, h.words.first);
      await begin(queue);
      for (var i = 0; i < 4; i++) {
        await h.state.commitPracticeSessionAnswer(
          submission: input(
            i,
            AnswerQuality.values[i],
            correct: i == 1 ? true : null,
          ),
          title: 'Quality',
          words: queue,
        );
      }
      expect(
        h.sql
            .select('SELECT quality FROM word_memory_events ORDER BY id')
            .map((r) => r['quality']),
        [1, 3, 4, 5],
      );
      final old = h.database;
      await h.rebuildState();
      old.dispose();
      final saved = await h.state.readPracticeRecovery('quality');
      expect(saved.answers.map((a) => a.quality), [1, 3, 4, 5]);
      expect(
        saved.engineSnapshot.answers.map((a) => a.quality),
        AnswerQuality.values,
      );
      final history = h.state.practiceSessionHistory.single;
      expect(history.qualityCounts, {
        'again': 1,
        'hard': 1,
        'good': 1,
        'easy': 1,
      });
      expect(history.objectiveAnswered, 1);
      expect(history.objectiveCorrect, 1);
      expect(history.remembered, 3);
    },
  );
  test(
    'same receipt replay is idempotent and conflicting quality or advice is rejected',
    () async {
      final queue = [h.words.first, h.words.first];
      await begin(queue);
      final first = input(0, AnswerQuality.again, decision: 'accepted');
      Future<void> commit(PracticeSessionSubmission s) =>
          h.state.commitPracticeSessionAnswer(
            submission: s,
            title: 'Quality',
            words: queue,
          );
      await commit(first);
      await commit(first);
      await expectLater(
        commit(input(0, AnswerQuality.again, decision: 'ignored')),
        throwsA(isA<Exception>()),
      );
      await expectLater(
        commit(input(0, AnswerQuality.hard)),
        throwsA(isA<Exception>()),
      );
      expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(1));
      expect(receipt(0)['adviceDecision'], 'accepted');
      expect((await h.state.readPracticeRecovery('quality')).cursor, 1);
    },
  );

  test(
    'native boundary rejects malformed v2 before writes and preserves legacy replay bytes',
    () async {
      final backup = await h.database.createSafetyBackup(
        reason: 'quality-contract',
      );
      final lock = PracticeWriterOwnership.acquire(h.database.dbPath);
      final ledger = NativePracticeSessionLedger.open(
        path: h.database.dbPath,
        backupPath: backup,
        owner: 'sqlite-mutex-v1:00000000-0000-0000-0000-000000000496',
      );
      try {
        ledger.startSession('quality', 'Quality', [h.words.first.id]);
        final valid = jsonDecode(input(0, AnswerQuality.good).payload) as Map;
        for (final bad in [
          {...valid, 'quality': 2},
          {...valid, 'answerVersion': 99},
          {...valid, 'objectiveCorrect': false, 'questionType': 'spelling'},
          {
            ...valid,
            'quality': 1,
            'remembered': false,
            'adviceDecision': 'accepted',
          },
        ]) {
          expect(
            () => ledger.commit('quality', 0, jsonEncode(bad)),
            throwsFormatException,
          );
        }
        expect(h.sql.select('SELECT * FROM word_memory_events'), isEmpty);
        expect(h.sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
        final legacy = Map.of(valid)
          ..remove('answerVersion')
          ..remove('objectiveCorrect')
          ..remove('adviceDecision')
          ..remove('suggestedReason');
        final oldBytes = jsonEncode(legacy);
        ledger.commit('quality', 0, oldBytes);
        expect(ledger.commit('quality', 0, oldBytes)['replayed'], true);
        expect(
          () => ledger.commit('quality', 0, jsonEncode(valid)),
          throwsStateError,
        );
        expect(
          h.sql
              .select('SELECT payload FROM practice_answer_receipts')
              .single['payload'],
          oldBytes,
        );
        expect(
          h.sql
              .select('SELECT quality FROM word_memory_events')
              .single['quality'],
          4,
        );
      } finally {
        ledger.close();
        lock.close();
      }
    },
  );

  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    for (final q in AnswerQuality.values) {
      testWidgets(
        'actual ${platform.name} ${q.name} page -> SQLite -> reopen -> result',
        (tester) async {
          debugDefaultTargetPlatformOverride = platform;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          h.state.updatePracticeSessionPreferences(
            showAnswerFeedbackDialog: true,
          );
          await h.mount(
            tester,
            PracticeSessionPage(title: 'Quality UI', words: [h.words.first]),
          );
          await h.tap(
            tester,
            q == AnswerQuality.again
                ? find.widgetWithText(OutlinedButton, 'Not yet')
                : find.widgetWithText(FilledButton, 'Remembered'),
          );
          await h.tap(
            tester,
            find.byKey(ValueKey('practice-quality-${q.storageValue}')),
          );
          await h.tap(
            tester,
            find.widgetWithText(FilledButton, 'Finish round'),
          );
          expect(receipt(0)['quality'], q.toSm2Quality());
          expect(receipt(0)['answerVersion'], 2);
          expect(
            h.sql
                .select('SELECT quality FROM word_memory_events')
                .single['quality'],
            q.toSm2Quality(),
          );
          await h.disposeUi(tester);
          final old = h.database;
          await tester.runAsync(() => h.rebuildState());
          old.dispose();
          final id =
              h.sql
                      .select('SELECT session_id FROM practice_sessions')
                      .single['session_id']
                  as String;
          final saved = await tester.runAsync(
            () => h.state.readPracticeRecovery(id),
          );
          await h.mount(tester, PracticeSessionPage.recovered(saved!));
          expect(
            find.byKey(const ValueKey('practice-session-result')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('practice-quality-summary')),
            findsOneWidget,
          );
          expect(
            h.state.practiceSessionHistory.single.qualityCounts[q.storageValue],
            1,
          );
          expect(
            h.sql.select('SELECT * FROM word_memory_events'),
            hasLength(1),
          );
          await h.disposeUi(tester);
          expect(tester.takeException(), isNull);
          debugDefaultTargetPlatformOverride = null;
        },
      );
    }
  }

  for (final decision in ['accepted', 'modified', 'ignored']) {
    testWidgets('local history suggestion is explicit and persists $decision', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      for (var i = 0; i < 2; i++) {
        h.database.insertWordMemoryEvent(
          wordId: h.words.first.id!,
          eventKind: 'weak',
          quality: 1,
          weakReasonIds: ['spelling'],
        );
      }
      h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: true);
      await h.mount(
        tester,
        PracticeSessionPage(title: 'Advice', words: [h.words.first]),
      );
      await h.tap(tester, find.widgetWithText(OutlinedButton, 'Not yet'));
      expect(
        tester
            .widget<FilterChip>(
              find.widgetWithText(FilterChip, 'Spelling').last,
            )
            .selected,
        false,
      );
      if (decision == 'accepted') {
        await h.tap(
          tester,
          find.byKey(const ValueKey('practice-advice-adopt')),
        );
      }
      if (decision == 'ignored') {
        await h.tap(
          tester,
          find.byKey(const ValueKey('practice-advice-ignore')),
        );
      }
      if (decision == 'modified') {
        await h.tap(tester, find.widgetWithText(FilterChip, 'Meaning').last);
      }
      await h.tap(tester, find.widgetWithText(FilledButton, 'Finish round'));
      expect(receipt(0)['adviceDecision'], decision);
      expect(receipt(0)['suggestedReason'], 'spelling');
      expect(
        (receipt(0)['weakReasonIds'] as List).contains('spelling'),
        decision == 'accepted',
      );
      await h.disposeUi(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final scenario in [
    (true, AnswerQuality.hard),
    (true, AnswerQuality.again),
    (false, AnswerQuality.again),
  ]) {
    final correct = scenario.$1;
    final rating = scenario.$2;
    testWidgets(
      'spelling correct=$correct rating=${rating.name} keeps objective result separate',
      (tester) async {
        h.state.updatePracticeSessionPreferences(
          showAnswerFeedbackDialog: true,
          defaultQuestionType: PracticeQuestionType.spelling,
        );
        await h.mount(
          tester,
          PracticeSessionPage(title: 'Objective', words: [h.words.first]),
        );
        await tester.enterText(
          find.byType(TextField),
          correct ? 'alpha' : 'wrong',
        );
        await h.tap(tester, find.widgetWithText(FilledButton, 'Submit'));
        await h.tap(
          tester,
          find.widgetWithText(
            FilledButton,
            correct ? 'Continue' : 'Continue as weak',
          ),
        );
        if (correct) {
          await h.tap(
            tester,
            find.byKey(ValueKey('practice-quality-${rating.storageValue}')),
          );
        } else {
          expect(
            tester
                .widget<ChoiceChip>(
                  find.byKey(const ValueKey('practice-quality-hard')),
                )
                .onSelected,
            isNull,
          );
        }
        await h.tap(tester, find.widgetWithText(FilledButton, 'Finish round'));
        expect(receipt(0)['objectiveCorrect'], correct);
        expect(receipt(0)['quality'], rating.toSm2Quality());
        expect(
          h.state.practiceSessionHistory.single.remembered,
          rating.isRemembered ? 1 : 0,
        );
        expect(
          h.state.practiceSessionHistory.single.objectiveCorrect,
          correct ? 1 : 0,
        );
        await h.disposeUi(tester);
      },
    );
  }

  for (final q in [AnswerQuality.hard, AnswerQuality.again]) {
    testWidgets('failed save retries frozen ${q.name} quality and advice', (
      tester,
    ) async {
      h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: true);
      h.sql.execute(
        "CREATE TRIGGER fail_quality BEFORE INSERT ON word_memory_events BEGIN SELECT RAISE(ABORT,'injected'); END",
      );
      await h.mount(
        tester,
        PracticeSessionPage(title: 'Retry quality', words: [h.words.first]),
      );
      await h.tap(
        tester,
        q == AnswerQuality.again
            ? find.widgetWithText(OutlinedButton, 'Not yet')
            : find.widgetWithText(FilledButton, 'Remembered'),
      );
      await h.tap(
        tester,
        find.byKey(ValueKey('practice-quality-${q.storageValue}')),
      );
      if (q == AnswerQuality.again) {
        await h.tap(
          tester,
          find.byKey(const ValueKey('practice-advice-adopt')),
        );
      }
      final staleEasy = tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('practice-quality-easy')),
          )
          .onSelected!;
      await h.tap(tester, find.widgetWithText(FilledButton, 'Finish round'));
      expect(h.sql.select('SELECT * FROM word_memory_events'), isEmpty);
      expect(
        h.sql.select('SELECT cursor FROM practice_sessions').single['cursor'],
        0,
      );
      staleEasy(true);
      h.sql.execute('DROP TRIGGER fail_quality');
      await h.tap(tester, find.widgetWithText(TextButton, 'Retry save'));
      expect(receipt(0)['quality'], q.toSm2Quality());
      expect(
        receipt(0)['adviceDecision'],
        q == AnswerQuality.again ? 'accepted' : 'none',
      );
      expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(1));
      await h.disposeUi(tester);
    });
  }

  testWidgets('meaning choice can be objectively correct and hard', (
    tester,
  ) async {
    h.state.updatePracticeSessionPreferences(
      showAnswerFeedbackDialog: true,
      defaultQuestionType: PracticeQuestionType.meaningChoice,
    );
    await h.mount(
      tester,
      PracticeSessionPage(
        title: 'Meaning',
        words: [
          ...h.words,
          const WordEntry(wordbookId: 0, word: 'gamma', meaning: 'third'),
          const WordEntry(wordbookId: 0, word: 'delta', meaning: 'fourth'),
        ],
      ),
    );
    await h.tap(tester, find.widgetWithText(FilledButton, 'first'));
    await h.tap(tester, find.widgetWithText(FilledButton, 'Continue'));
    await h.tap(tester, find.byKey(const ValueKey('practice-quality-hard')));
    await h.tap(tester, find.widgetWithText(FilledButton, 'Next word'));
    expect(receipt(0)['quality'], 3);
    expect(receipt(0)['objectiveCorrect'], true);
    expect(receipt(0)['questionType'], 'meaning_choice');
    await h.disposeUi(tester);
  });

  testWidgets(
    'quality and advice controls fit seven languages at 375dp and enlarged text',
    (tester) async {
      tester.view.physicalSize = const Size(375, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final locale in ['zh', 'en', 'ja', 'de', 'fr', 'es', 'ru']) {
        await h.mount(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: PracticeQualityControls(
                  i18n: AppI18n(locale),
                  quality: AnswerQuality.again,
                  objectiveCorrect: false,
                  suggestionLabel: 'spelling',
                  fromHistory: true,
                  adviceDecision: 'ignored',
                  onQuality: (_) {},
                  onAdopt: () {},
                  onIgnore: () {},
                ),
              ),
            ),
          ),
          textScale: 1.5,
        );
        expect(tester.takeException(), isNull, reason: locale);
        expect(
          tester
              .getSize(find.byKey(const ValueKey('practice-quality-again')))
              .height,
          greaterThanOrEqualTo(48),
        );
      }
      await h.disposeUi(tester);
    },
  );
}

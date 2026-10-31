import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/review_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/word_row.dart';

import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  final i18n = AppI18n('en');
  final dueLabel = i18n.t(
    'inline.ui.pages.practice_notebook_page.due_now_30a228',
  );
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PracticeRecoveryHarness();
    await h.setUp();
    await h.state.init();
    await h.state.selectWordbook(
      h.state.wordbooks.firstWhere((b) => b.id == h.words.first.wordbookId),
    );
    h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: false);
  });
  tearDown(() => h.tearDown());

  Finder dueStat(String value) => find.descendant(
    of: find.byWidgetPredicate(
      (w) =>
          w is Column &&
          w.children.whereType<Text>().any((t) => t.data == dueLabel),
    ),
    matching: find.text(value),
  );

  Future<void> answer(
    WidgetTester tester,
    WordEntry entry,
    AnswerQuality quality, {
    required String id,
    DateTime? at,
  }) => h.drive(
    tester,
    () => h.state.commitPracticeSessionAnswer(
      submission: PracticeSessionSubmission(
        question: PracticeQuestionIdentity(sessionId: id, index: 0),
        entry: entry,
        quality: quality,
        remembered: quality.isRemembered,
        createdAt: at ?? DateTime.now(),
        questionType: 'flashcard',
      ),
      title: 'Due state',
      words: [entry],
    ),
  );

  Future<void> seed(WidgetTester tester, {bool lapse = false}) async {
    await answer(
      tester,
      h.words.first,
      AnswerQuality.good,
      id: 'stable',
      at: DateTime.now().subtract(const Duration(minutes: 15)),
    );
    if (lapse) {
      await answer(
        tester,
        h.words.last,
        AnswerQuality.good,
        id: 'before-lapse',
      );
    }
    await answer(tester, h.words.last, AnswerQuality.again, id: 'again');
    final progress = h.state.memoryProgressForWordEntry(h.words.last)!;
    expect(progress.nextReview!.isAfter(DateTime.now()), isTrue);
    expect(progress.consecutiveCorrect, 0);
    expect(progress.timesCorrect, lapse ? 1 : 0);
    expect(h.state.learningDailySchedule().dueEntries.map((w) => w.id), [
      h.words.last.id,
    ]);
    // Immediate reinforcement must not re-add today's committed entries to
    // the quota-driven plan, which excludes words already answered today.
    expect(h.state.learningTodayPlan()!.queue, isEmpty);
  }

  void wideView(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> sortDue(WidgetTester tester) => h.tap(
    tester,
    find.widgetWithText(
      ChoiceChip,
      i18n.t('inline.ui.pages.practice_notebook_page.due_first_f4f1fa'),
    ),
  );

  Future<void> startReview(WidgetTester tester) => h.tap(
    tester,
    find.widgetWithText(
      FilledButton,
      i18n.t('inline.ui.pages.practice_notebook_page.start_review_36dd6d'),
    ),
  );

  Future<void> finish(WidgetTester tester) async {
    final button = find.widgetWithText(
      OutlinedButton,
      i18n.t('inline.ui.pages.practice_session_page.finish_10bd36'),
    );
    await h.drive(tester, () async {
      await tester.scrollUntilVisible(
        button,
        300,
        scrollable: find.byType(Scrollable).first,
      );
    });
    await h.tap(tester, button);
  }

  for (final lapse in [false, true]) {
    testWidgets(
      'failed word lapse=$lapse stays due in preview and start queue',
      (tester) async {
        wideView(tester);
        await seed(tester, lapse: lapse);
        await h.mount(
          tester,
          ReviewSessionPage(title: 'Preview', words: h.words),
        );
        expect(dueStat('1'), findsOneWidget);
        await sortDue(tester);
        expect(
          tester
              .widgetList<WordRow>(find.byType(WordRow))
              .map((w) => w.word.id),
          [h.words.last.id, h.words.first.id],
        );
        await startReview(tester);
        final page = tester.widget<PracticeSessionPage>(
          find.byType(PracticeSessionPage),
        );
        expect(page.words.map((w) => w.id), [
          h.words.last.id,
          h.words.first.id,
        ]);
        expect(tester.takeException(), isNull);
        await h.disposeUi(tester);
      },
    );

    testWidgets('progress summary lapse=$lapse follows committed recovery', (
      tester,
    ) async {
      await seed(tester, lapse: lapse);
      await h.mount(
        tester,
        const Scaffold(
          body: PracticePage(section: PracticeHubSection.progress),
        ),
      );
      final card = find.byKey(const ValueKey('practice-wrong-notebook-card'));
      await h.drive(tester, () async {
        await tester.scrollUntilVisible(
          card,
          250,
          scrollable: find.byType(Scrollable).first,
        );
      });
      expect(find.descendant(of: card, matching: dueStat('1')), findsOneWidget);
      var global = 0;
      void onGlobal() => global++;
      h.state.addListener(onGlobal);
      await answer(tester, h.words.last, AnswerQuality.good, id: 'recovered');
      expect(global, 0);
      h.state.removeListener(onGlobal);
      expect(find.descendant(of: card, matching: dueStat('0')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    });
  }

  testWidgets(
    'preview answer, result and return keeps Again due until success',
    (tester) async {
      wideView(tester);
      await h.mount(
        tester,
        ReviewSessionPage(title: 'Round trip', words: [h.words.last]),
      );
      expect(dueStat('1'), findsOneWidget);
      await startReview(tester);
      await h.tap(tester, find.widgetWithText(OutlinedButton, 'Not yet'));
      expect(
        find.byKey(const ValueKey('practice-session-result')),
        findsOneWidget,
      );
      final progress = h.state.memoryProgressForWordEntry(h.words.last)!;
      expect(progress.nextReview!.isAfter(DateTime.now()), isTrue);
      await finish(tester);
      expect(find.byType(ReviewSessionPage), findsOneWidget);
      expect(dueStat('1'), findsOneWidget);
      await startReview(tester);
      await h.tap(tester, find.widgetWithText(FilledButton, 'Remembered'));
      await finish(tester);
      expect(dueStat('0'), findsOneWidget);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(2),
      );
      expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(2));
      expect(h.state.practiceSessionHistory, hasLength(2));
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );

  testWidgets('failed recovery commit stays due, original retry publishes once', (
    tester,
  ) async {
    wideView(tester);
    await seed(tester);
    await h.mount(tester, ReviewSessionPage(title: 'Retry', words: h.words));
    await sortDue(tester);
    final submission = PracticeSessionSubmission(
      question: const PracticeQuestionIdentity(
        sessionId: 'recover-retry',
        index: 0,
      ),
      entry: h.words.last,
      remembered: true,
      quality: AnswerQuality.good,
      createdAt: DateTime.now(),
    );
    Future<void> commit() => h.state.commitPracticeSessionAnswer(
      submission: submission,
      title: 'Recover retry',
      words: [h.words.last],
    );
    h.sql.execute(
      "CREATE TRIGGER fail_due_recovery BEFORE INSERT ON word_memory_events BEGIN SELECT RAISE(ABORT, 'injected due recovery failure'); END",
    );
    await h.drive(
      tester,
      () => expectLater(
        commit(),
        throwsA(
          predicate(
            (e) => e.toString().contains('injected due recovery failure'),
          ),
        ),
      ),
    );
    expect(dueStat('1'), findsOneWidget);
    expect(
      h.sql.select('SELECT * FROM practice_answer_receipts'),
      hasLength(2),
    );
    expect(
      h.state.memoryProgressForWordEntry(h.words.last)!.consecutiveCorrect,
      0,
    );
    h.sql.execute('DROP TRIGGER fail_due_recovery');
    await h.drive(tester, commit);
    expect(dueStat('0'), findsOneWidget);
    expect(
      tester.widgetList<WordRow>(find.byType(WordRow)).map((w) => w.word.id),
      h.words.map((w) => w.id),
    );
    await h.drive(tester, commit);
    expect(dueStat('0'), findsOneWidget);
    expect(
      h.sql.select('SELECT * FROM practice_answer_receipts'),
      hasLength(3),
    );
    expect(h.sql.select('SELECT * FROM word_memory_events'), hasLength(3));
    expect(h.state.memoryProgressForWordEntry(h.words.last)!.timesPlayed, 2);
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });

  testWidgets(
    'normally overdue and future successful words keep calendar order',
    (tester) async {
      wideView(tester);
      await answer(
        tester,
        h.words.first,
        AnswerQuality.good,
        id: 'overdue',
        at: DateTime.now().subtract(const Duration(days: 3)),
      );
      await answer(tester, h.words.last, AnswerQuality.good, id: 'future');
      await h.mount(
        tester,
        ReviewSessionPage(title: 'Calendar', words: h.words.reversed.toList()),
      );
      expect(dueStat('1'), findsOneWidget);
      await sortDue(tester);
      expect(
        tester.widgetList<WordRow>(find.byType(WordRow)).map((w) => w.word.id),
        h.words.map((w) => w.id),
      );
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );
}

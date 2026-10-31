import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/review_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/widgets/word_row.dart';
import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  final i18n = AppI18n('en');
  final startLabel = i18n.t(
    'inline.ui.pages.practice_notebook_page.start_review_36dd6d',
  );
  final trackedLabel = i18n.t(
    'inline.ui.pages.review_session_page.tracked_304668',
  );
  final dueLabel = i18n.t(
    'inline.ui.pages.practice_notebook_page.due_now_30a228',
  );
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    h = PracticeRecoveryHarness();
    await h.setUp();
    await h.state.init();
    h.state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: false);
  });
  tearDown(() async => h.tearDown());

  Finder stat(String label, String value) => find.descendant(
    of: find.byWidgetPredicate(
      (w) =>
          w is Column &&
          w.children.whereType<Text>().any((t) => t.data == label),
    ),
    matching: find.text(value),
  );

  for (final orderKey in [
    'inline.ui.pages.practice_notebook_page.due_first_f4f1fa',
    'inline.ui.pages.practice_notebook_page.weak_first_220485',
  ]) {
    testWidgets(
      '$orderKey refreshes counts, order and launch queue without global notification',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1000, 1200);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await h.mount(
          tester,
          ReviewSessionPage(title: 'Preview', words: h.words),
        );
        await h.tap(tester, find.widgetWithText(ChoiceChip, i18n.t(orderKey)));
        expect(stat(trackedLabel, '0'), findsOneWidget);
        var global = 0;
        void onGlobal() => global++;
        h.state.addListener(onGlobal);
        await h.drive(
          tester,
          () => h.state.commitPracticeSessionAnswer(
            submission: PracticeSessionSubmission(
              question: const PracticeQuestionIdentity(
                sessionId: 'preview-progress',
                index: 0,
              ),
              entry: h.words.first,
              remembered: true,
              createdAt: DateTime.now(),
            ),
            title: 'Committed progress',
            words: [h.words.first],
          ),
        );
        expect(global, 0);
        h.state.removeListener(onGlobal);
        expect(stat(trackedLabel, '1'), findsOneWidget);
        expect(stat(dueLabel, '1'), findsOneWidget);
        expect(
          tester
              .widgetList<WordRow>(find.byType(WordRow))
              .map((row) => row.word.id),
          [h.words.last.id, h.words.first.id],
        );
        await h.tap(tester, find.widgetWithText(FilledButton, startLabel));
        final session = tester.widget<PracticeSessionPage>(
          find.byType(PracticeSessionPage),
        );
        expect(session.words.map((w) => w.id), [
          h.words.last.id,
          h.words.first.id,
        ]);
        expect(
          h.sql.select('SELECT * FROM practice_answer_receipts'),
          hasLength(1),
        );
        expect(tester.takeException(), isNull);
        await h.disposeUi(tester);
      },
    );
  }

  testWidgets(
    'actual preview to practice to result and back shows committed progress',
    (tester) async {
      await h.mount(
        tester,
        ReviewSessionPage(title: 'Round trip', words: [h.words.first]),
      );
      expect(stat(trackedLabel, '0'), findsOneWidget);
      await h.tap(tester, find.widgetWithText(FilledButton, startLabel));
      await h.tap(tester, find.widgetWithText(FilledButton, 'Remembered'));
      expect(
        find.byKey(const ValueKey('practice-session-result')),
        findsOneWidget,
      );
      await h.drive(
        tester,
        () => Navigator.of(
          tester.element(find.byType(PracticeSessionPage)),
        ).pop(),
      );
      expect(find.byType(ReviewSessionPage), findsOneWidget);
      expect(stat(trackedLabel, '1'), findsOneWidget);
      expect(stat(dueLabel, '0'), findsOneWidget);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );
  testWidgets(
    'failed transaction leaves preview unchanged and retry publishes only once',
    (tester) async {
      await h.mount(
        tester,
        ReviewSessionPage(title: 'Retry preview', words: [h.words.first]),
      );
      h.sql.execute(
        "CREATE TRIGGER fail_preview_answer BEFORE INSERT ON word_memory_events BEGIN SELECT RAISE(ABORT, 'injected preview failure'); END",
      );
      final submission = PracticeSessionSubmission(
        question: const PracticeQuestionIdentity(
          sessionId: 'preview-retry',
          index: 0,
        ),
        entry: h.words.first,
        remembered: true,
        createdAt: DateTime.now(),
      );
      Future<void> commit() => h.state.commitPracticeSessionAnswer(
        submission: submission,
        title: 'Retry preview',
        words: [h.words.first],
      );
      await h.drive(
        tester,
        () => expectLater(
          commit(),
          throwsA(
            predicate(
              (error) => error.toString().contains('injected preview failure'),
            ),
          ),
        ),
      );
      expect(stat(trackedLabel, '0'), findsOneWidget);
      expect(stat(dueLabel, '1'), findsOneWidget);
      expect(h.sql.select('SELECT * FROM practice_answer_receipts'), isEmpty);
      h.sql.execute('DROP TRIGGER fail_preview_answer');
      await h.drive(tester, commit);
      expect(stat(trackedLabel, '1'), findsOneWidget);
      expect(stat(dueLabel, '0'), findsOneWidget);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      await h.drive(tester, commit);
      expect(stat(trackedLabel, '1'), findsOneWidget);
      expect(
        h.sql.select('SELECT * FROM practice_answer_receipts'),
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );
}

part of 'practice_process_recovery_test.dart';

Future<Map<String, Object?>> _verifyResultWorkflow(
  WidgetTester tester,
  PracticeProcessSandbox sandbox,
  AppState state,
) async {
  Future<void> scrollTap(Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await _tapVisible(tester, finder);
  }

  expect(state.practiceSessionHistory.length, 1);
  expect(state.practiceWrongNotebookEntries.map((w) => w.word), ['alpha']);
  await scrollTap(find.byKey(const ValueKey('practice-result-report')));
  await _until(
    tester,
    () => find.byType(PracticeReviewPage).evaluate().isNotEmpty,
  );
  await scrollTap(find.byKey(const ValueKey('practice-report-review')));
  await _until(
    tester,
    () => find.byType(PracticeNotebookPage).evaluate().isNotEmpty,
  );
  await scrollTap(find.widgetWithText(ChoiceChip, 'Due now'));
  await scrollTap(find.byKey(const ValueKey('practice-notebook-start')));
  await _until(
    tester,
    () => find.byType(PracticeSessionPage).evaluate().isNotEmpty,
  );
  final page = tester.widget<PracticeSessionPage>(
    find.byType(PracticeSessionPage),
  );
  expect(page.words.map((w) => w.word), ['alpha']);
  expect(page.rotationKey, isNull);
  await scrollTap(find.text('Remembered'));
  await _until(
    tester,
    () => find
        .byKey(const ValueKey('practice-quality-good'))
        .evaluate()
        .isNotEmpty,
  );
  await scrollTap(find.byKey(const ValueKey('practice-quality-good')));
  await scrollTap(find.text('Finish round'));
  await _until(tester, () => state.practiceSessionHistory.length == 2);
  expect(state.practiceTodayReviewed, 5);
  expect(state.practiceWrongNotebookEntries, isEmpty);
  Navigator.of(tester.element(find.byType(PracticeSessionPage))).pop();
  await _until(
    tester,
    () => find.byType(PracticeNotebookPage).evaluate().isNotEmpty,
  );
  expect(find.byKey(const ValueKey('practice-notebook-start')), findsNothing);
  Navigator.of(tester.element(find.byType(PracticeNotebookPage))).pop();
  await _until(
    tester,
    () => find.byType(PracticeReviewPage).evaluate().isNotEmpty,
  );
  await tester.scrollUntilVisible(
    find.text('Wrong notebook review').last,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  expect(find.text('Wrong notebook review'), findsWidgets);
  final db = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
  try {
    int count(String table) =>
        db.select('SELECT COUNT(*) n FROM $table').single['n'] as int;
    final receipts = count('practice_answer_receipts');
    final events = count('word_memory_events');
    expect(receipts, 5);
    expect(events, 5);
    expect(count('practice_task_outbox'), 0);
    expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
    return {
      'receipts': receipts,
      'events': events,
      'history': 2,
      'notebook': 0,
      'todayReviewed': state.practiceTodayReviewed,
      'sessions': count('practice_sessions'),
      'integrity': 'ok',
    };
  } finally {
    db.dispose();
  }
}

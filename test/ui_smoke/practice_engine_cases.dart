part of '../ui_smoke_test.dart';

void _registerPracticeEngineCases() {
  _registerCanceledConfirmationCase();
  testWidgets('session engine restart keeps prior callbacks out of new round', (
    tester,
  ) async {
    final state = _answerState(feedback: false);
    await _pumpPage(
      tester,
      state: state,
      child: const PracticeSessionPage(
        title: 'Restart',
        words: [_answerWordsFirst],
      ),
    );
    final first = await _answerAction(tester, 'Remembered');
    first();
    await tester.pumpAndSettle();
    expect(state.practiceSessionHistory.single.total, 1);
    final repeat = find.byKey(const ValueKey('practice-result-repeat'));
    await tester.scrollUntilVisible(
      repeat,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    tester.widget<OutlinedButton>(repeat).onPressed!();
    await tester.pumpAndSettle();
    first();
    await tester.pumpAndSettle();
    expect(state.practiceTodayReviewed, 1);
    expect(state.practiceTodaySessions, 1);
    (await _answerAction(tester, 'Remembered'))();
    await tester.pumpAndSettle();
    expect(state.practiceTodayReviewed, 2);
    expect(state.practiceTodaySessions, 2);
    expect(state.practiceSessionHistory.length, 2);
  });

  testWidgets(
    'session engine inline confirmation cannot commit another position',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        final state = _answerState();
        await _pumpPage(
          tester,
          state: state,
          child: const PracticeSessionPage(
            title: 'Repeated positions',
            words: [_answerWordsFirst, _answerWordsFirst, _answerWordsFirst],
          ),
        );
        (await _answerAction(tester, 'Remembered'))();
        await tester.pumpAndSettle();
        final firstConfirmation = await _answerAction(tester, 'Next word');
        firstConfirmation();
        await tester.pumpAndSettle();
        (await _answerAction(tester, 'Remembered'))();
        await tester.pumpAndSettle();
        firstConfirmation();
        await tester.pumpAndSettle();
        expect(state.practiceTodayReviewed, 1);
        (await _answerAction(tester, 'Next word'))();
        await tester.pumpAndSettle();
        expect(state.practiceTodayReviewed, 2);
        expect(state.practiceTodaySessions, 1);
        expect(state.practiceSessionHistory, isEmpty);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}

void _registerCanceledConfirmationCase() {
  testWidgets(
    'session engine canceled confirmation cannot commit a fresh attempt',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        final state = _answerState();
        await _pumpPage(
          tester,
          state: state,
          child: const PracticeSessionPage(title: 'Retry', words: _answerWords),
        );
        (await _answerAction(tester, 'Remembered'))();
        await tester.pumpAndSettle();
        final canceled = await _answerAction(tester, 'Next word');
        await tester.ensureVisible(find.text('Back'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Back'));
        await tester.pumpAndSettle();
        (await _answerAction(tester, 'Remembered'))();
        await tester.pumpAndSettle();
        canceled();
        await tester.pumpAndSettle();
        expect(state.practiceTodayReviewed, 0);
        expect(state.practiceTodaySessions, 0);
        (await _answerAction(tester, 'Next word'))();
        await tester.pumpAndSettle();
        expect(state.practiceTodayReviewed, 1);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}

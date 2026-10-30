part of '../ui_smoke_test.dart';

void _registerPracticeSaveCases() {
  testWidgets('durable page waits for save and blocks duplicate confirmation', (
    tester,
  ) async {
    final state = _answerState(feedback: false);
    final gate = Completer<void>();
    state.practiceCommitGate = gate;
    await _pumpPage(
      tester,
      state: state,
      child: const PracticeSessionPage(title: 'Save', words: _answerWords),
    );
    final action = await _answerAction(tester, 'Remembered');
    action();
    action();
    await tester.pump();
    expect(find.text('Saving…'), findsOneWidget);
    expect(state.practiceTodayReviewed, 0);
    expect(state.practiceCommitAttempts, hasLength(1));
    final popScope =
        tester.widget(find.byWidgetPredicate((widget) => widget is PopScope))
            as PopScope;
    expect(popScope.canPop, false);
    gate.complete();
    await tester.pumpAndSettle();
    expect(state.practiceTodayReviewed, 1);
    expect(find.text('Saving…'), findsNothing);
    expect(find.text('bravo'), findsOneWidget);
  });

  testWidgets(
    'durable page failure retries the original payload on a narrow screen',
    (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final state = _answerState(feedback: false)
        ..failNextPracticeCommit = true;
      await _pumpPage(
        tester,
        state: state,
        wrapInScaffold: false,
        child: const PracticeSessionPage(title: 'Retry', words: _answerWords),
      );
      (await _answerAction(tester, 'Remembered'))();
      await tester.pumpAndSettle();
      expect(state.practiceTodayReviewed, 0);
      expect(find.text('Save could not be confirmed'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final original = state.practiceCommitAttempts.single;
      await tester.tap(find.text('Retry save'));
      await tester.pumpAndSettle();
      expect(state.practiceTodayReviewed, 1);
      expect(state.practiceCommitAttempts, hasLength(2));
      expect(identical(original, state.practiceCommitAttempts.last), true);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('durable page disposal does not cancel an accepted answer', (
    tester,
  ) async {
    final state = _answerState(feedback: false);
    final gate = Completer<void>();
    state.practiceCommitGate = gate;
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    await _pumpPage(
      tester,
      state: state,
      child: ValueListenableBuilder<bool>(
        valueListenable: visible,
        builder: (_, show, _) => show
            ? const PracticeSessionPage(
                title: 'Leave',
                words: [_answerWordsFirst],
              )
            : const SizedBox(),
      ),
    );
    (await _answerAction(tester, 'Remembered'))();
    await tester.pump();
    visible.value = false;
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(state.practiceTodayReviewed, 1);
    expect(state.practiceSessionHistory, hasLength(1));
    expect(tester.takeException(), isNull);
  });
}

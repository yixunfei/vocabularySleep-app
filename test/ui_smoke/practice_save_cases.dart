part of '../ui_smoke_test.dart';

void _registerPracticeSaveCases() {
  testWidgets('saving and failed answer exclude question keyboard focus', (
    tester,
  ) async {
    final state = _answerState(feedback: false);
    final gate = Completer<void>();
    state.practiceCommitGate = gate;
    state.failNextPracticeCommit = true;
    await _pumpPage(
      tester,
      state: state,
      child: const PracticeSessionPage(title: 'Focus', words: _answerWords),
    );
    final reveal = find.text('Reveal answer');
    await tester.ensureVisible(reveal);
    final node = Focus.of(tester.element(reveal));
    node.requestFocus();
    await tester.pump();
    expect(node.hasFocus, true);
    (await _answerAction(tester, 'Remembered'))();
    await tester.pump();
    expect(node.canRequestFocus, false);
    expect(node.hasFocus, false);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Retry save'), findsOneWidget);
    expect(node.canRequestFocus, false);
    await tester.tap(find.text('Retry save'));
    await tester.pumpAndSettle();
    expect(state.practiceTodayReviewed, 1);
  });

  testWidgets('save retry fits landscape keyboard and 2x text', (tester) async {
    tester.view.physicalSize = const Size(812, 375);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 160);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final state = _answerState(feedback: false)..failNextPracticeCommit = true;
    await _pumpPage(
      tester,
      state: state,
      wrapInScaffold: false,
      child: const PracticeSessionPage(title: 'Retry', words: _answerWords),
    );
    (await _answerAction(tester, 'Remembered'))();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final retry = find.widgetWithText(TextButton, 'Retry save');
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(state.practiceTodayReviewed, 1);
    expect(tester.takeException(), isNull);
  });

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
      Focus.of(tester.element(find.text('Retry save'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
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

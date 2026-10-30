part of '../ui_smoke_test.dart';

Wordbook _deferredPracticeBook(int id) => Wordbook(
  id: id,
  name: 'Deferred $id',
  path: 'custom:deferred-$id',
  wordCount: 2500,
  createdAt: DateTime(2026, 10, 30),
);

_FakeAppState _deferredPracticeState() {
  final book = _deferredPracticeBook(7);
  return _FakeAppState.sample(
    uiLanguage: 'en',
    words: const <WordEntry>[],
    selectedWordbook: book,
    wordbooks: <Wordbook>[book],
    selectedWordbookLoaded: false,
    selectedWordbookRequiresOnDemandLoad: true,
  )..loadSelectedWordbookResult = false;
}

void _registerPracticeLifecycleCases() {
  testWidgets('practice auto-load waits for module enablement', (tester) async {
    final state = _deferredPracticeState();
    state.setModuleEnabled(ModuleIds.practice, false);
    await _pumpPage(tester, state: state, child: const PracticePage());
    expect(state.loadSelectedWordbookCalls, 0);

    state.setModuleEnabled(ModuleIds.practice, true);
    await tester.pumpAndSettle();
    expect(state.loadSelectedWordbookCalls, 1);
  });

  testWidgets('practice auto-load waits for active tab and does not retry', (
    tester,
  ) async {
    final state = _deferredPracticeState();
    final active = ValueNotifier<bool>(false);
    addTearDown(active.dispose);
    await _pumpPage(
      tester,
      state: state,
      child: ValueListenableBuilder<bool>(
        valueListenable: active,
        builder: (_, value, _) => PracticePage(isActive: value),
      ),
    );
    expect(state.loadSelectedWordbookCalls, 0);
    active.value = true;
    await tester.pumpAndSettle();
    expect(state.loadSelectedWordbookCalls, 1);
    active.value = false;
    await tester.pumpAndSettle();
    active.value = true;
    await tester.pumpAndSettle();
    expect(state.loadSelectedWordbookCalls, 1);
    expect(find.text('Load current wordbook'), findsOneWidget);
  });

  testWidgets(
    'practice auto-load remembers failed books after switching back',
    (tester) async {
      final state = _deferredPracticeState();
      final firstBook = state.selectedWordbook!;
      await _pumpPage(tester, state: state, child: const PracticePage());
      await state.selectWordbook(_deferredPracticeBook(8));
      await tester.pumpAndSettle();
      await state.selectWordbook(firstBook);
      await tester.pumpAndSettle();
      expect(state.loadSelectedWordbookCalls, 2);

      // 自动失败仍允许用户明确重试。
      state.loadSelectedWordbookResult = true;
      await tester.tap(find.text('Load current wordbook'));
      await tester.pumpAndSettle();
      expect(state.loadSelectedWordbookCalls, 3);
      expect(find.text('Load current wordbook'), findsNothing);
    },
  );

  _registerPracticeFrameBoundaryCases();
}

void _registerPracticeFrameBoundaryCases() {
  testWidgets('practice auto-load ignores wordbook changed before frame end', (
    tester,
  ) async {
    final state = _deferredPracticeState();
    // 此回调先于页面的加载回调执行，复现 build 后词书已切换的窗口。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(state.selectWordbook(_deferredPracticeBook(8)));
    });
    await _pumpPage(
      tester,
      state: state,
      child: const PracticePage(),
      settle: false,
    );
    expect(state.loadSelectedWordbookCalls, 0);
    await tester.pumpAndSettle();
    expect(state.loadSelectedWordbookCalls, 1);
  });

  testWidgets('practice auto-load rechecks module at frame end', (
    tester,
  ) async {
    final state = _deferredPracticeState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      state.setModuleEnabled(ModuleIds.practice, false);
    });
    await _pumpPage(tester, state: state, child: const PracticePage());
    expect(state.loadSelectedWordbookCalls, 0);
    state.setModuleEnabled(ModuleIds.practice, true);
    await tester.pumpAndSettle();
    // 被取消的回调不能消耗自动加载机会。
    expect(state.loadSelectedWordbookCalls, 1);
  });
}

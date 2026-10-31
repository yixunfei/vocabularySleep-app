part of '../ui_smoke_test.dart';

const _hubWords = [
  WordEntry(id: 1, wordbookId: 1, word: 'Alpha', fields: <WordFieldItem>[]),
  WordEntry(id: 2, wordbookId: 1, word: 'Beta', fields: <WordFieldItem>[]),
];
StudyPage _hubStudy({bool active = true, VoidCallback? open}) => StudyPage(
  isActive: active,
  selectedTab: StudyStartupTab.play,
  onSelectTab: (_) {},
  onOpenPractice: open ?? _noop,
  onAttachLibraryScrollToTop: (_) {},
);

void _registerPracticeHubCases() {
  testWidgets('hub goal wizard supports enlarged text with a narrow keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final state = _FakeAppState.sample(uiLanguage: 'de', words: _hubWords);
    await _pumpPage(tester, state: state, child: const PracticePage());
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('practice-goal-entry')),
      150,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('practice-goal-entry')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('practice-goal-entry')));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(
      find.text(AppI18n('de').t('practice.learning.wizard_next')),
    );
    await tester.tap(
      find.text(AppI18n('de').t('practice.learning.wizard_next')),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('hub study opens plan and actual session in two taps', (
    tester,
  ) async {
    final state = _FakeAppState.sample(uiLanguage: 'en', words: _hubWords);
    final showPractice = ValueNotifier(false);
    addTearDown(showPractice.dispose);
    await _pumpPage(
      tester,
      state: state,
      child: ValueListenableBuilder<bool>(
        valueListenable: showPractice,
        builder: (_, opened, _) => opened
            ? const PracticePage()
            : _hubStudy(open: () => showPractice.value = true),
      ),
    );
    expect(find.text('Review 0 · New 2 · Deferred 0'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('study-practice-plan')));
    await tester.pumpAndSettle();
    expect(find.text('Review 0 · New 2 · Deferred 0'), findsOneWidget);
    expect(find.text('7-word warmup'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('practice-today-start')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PracticeSessionPage>(find.byType(PracticeSessionPage))
          .words
          .map((e) => e.id),
      [1, 2],
    );
  });

  testWidgets(
    'hub study continues saved practice without constructing a new session',
    (tester) async {
      final state = _FakeAppState.sample(uiLanguage: 'en', words: _hubWords);
      await _pumpPage(tester, state: state, child: _hubStudy());
      await tester.tap(find.byKey(const ValueKey('study-practice-continue')));
      await tester.pumpAndSettle();
      expect(find.byType(PracticeRecoveryPage), findsOneWidget);
      expect(find.byType(PracticeSessionPage), findsNothing);
      expect(state.practiceCommitAttempts, isEmpty);
    },
  );

  testWidgets('hub import locks both study actions and defers auto loading', (
    tester,
  ) async {
    final state = _deferredPracticeState();
    state.emitWordbookImportProgress(
      const WordbookImportProgressSnapshot(
        active: true,
        name: 'Import',
        processedEntries: 0,
        totalEntries: null,
      ),
    );
    await _pumpPage(tester, state: state, child: _hubStudy(), settle: false);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('study-practice-plan')),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('study-practice-continue')),
          )
          .onPressed,
      isNull,
    );
    await _pumpPage(
      tester,
      state: state,
      child: const PracticePage(),
      settle: false,
    );
    expect(state.loadSelectedWordbookCalls, 0);
    expect(find.byKey(const ValueKey('practice-today-start')), findsNothing);
    state.emitWordbookImportProgress(WordbookImportProgressSnapshot.idle);
    state.notifyUnrelatedChange();
    await tester.pumpAndSettle();
    expect(state.loadSelectedWordbookCalls, 1);
  });

  testWidgets('hub disabling practice keeps study playback available', (
    tester,
  ) async {
    final state = _FakeAppState.sample(uiLanguage: 'en', words: _hubWords);
    await _pumpPage(tester, state: state, child: _hubStudy());
    state.setModuleEnabled(ModuleIds.practice, false);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('study-practice-plan')), findsNothing);
    expect(find.byType(PlayPage), findsOneWidget);
    state.setModuleEnabled(ModuleIds.practice, true);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('study-practice-plan')), findsOneWidget);
  });

  testWidgets('hub hidden study removes plan subscriptions and timer', (
    tester,
  ) async {
    final state = _FakeAppState.sample(uiLanguage: 'en', words: _hubWords);
    final active = ValueNotifier(true);
    addTearDown(active.dispose);
    await _pumpPage(
      tester,
      state: state,
      child: ValueListenableBuilder<bool>(
        valueListenable: active,
        builder: (_, shown, _) => _hubStudy(active: shown),
      ),
    );
    expect(state.todayPlanReadCount, greaterThan(0));
    active.value = false;
    await tester.pump();
    final before = state.todayPlanReadCount;
    state.notifyUnrelatedChange();
    state._practiceRevision.value++;
    await tester.pump(const Duration(minutes: 2));
    expect(state.todayPlanReadCount, before);
    active.value = true;
    await tester.pumpAndSettle();
    expect(state.todayPlanReadCount, greaterThan(before));
  });

  testWidgets('hub goal wizard updates today preview before launch', (
    tester,
  ) async {
    final state = _FakeAppState.sample(uiLanguage: 'en', words: _hubWords);
    await _pumpPage(tester, state: state, child: const PracticePage());
    await tester.ensureVisible(
      find.byKey(const ValueKey('practice-goal-entry')),
    );
    await tester.tap(find.byKey(const ValueKey('practice-goal-entry')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(AppI18n('en').t('practice.learning.wizard_next')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(AppI18n('en').t('practice.learning.wizard_next')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '1');
    await tester.tap(
      find.text(AppI18n('en').t('practice.learning.wizard_save')),
    );
    await tester.pumpAndSettle();
    expect(state.learningGoal!.dailyNewQuota, 1);
    expect(find.text('Review 0 · New 1 · Deferred 0'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('practice-today-start')),
    );
    await tester.tap(find.byKey(const ValueKey('practice-today-start')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PracticeSessionPage>(find.byType(PracticeSessionPage))
          .words
          .length,
      1,
    );
  });

  testWidgets(
    'hub study entry fits narrow landscape keyboard and enlarged seven languages',
    (tester) async {
      tester.view.physicalSize = const Size(375, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final locale in ['zh', 'en', 'ja', 'de', 'fr', 'es', 'ru']) {
        final state = _FakeAppState.sample(
          uiLanguage: locale,
          words: _hubWords,
        );
        await _pumpPage(
          tester,
          state: state,
          child: const MediaQuery(
            data: MediaQueryData(
              size: Size(375, 400),
              viewInsets: EdgeInsets.only(bottom: 160),
              textScaler: TextScaler.linear(1.5),
            ),
            child: StudyPracticeEntry(onOpenPractice: _noop),
          ),
        );
        expect(tester.takeException(), isNull, reason: locale);
        expect(
          tester
              .getSize(find.byKey(const ValueKey('study-practice-plan')))
              .height,
          greaterThanOrEqualTo(48),
        );
        expect(
          tester
              .getSize(find.byKey(const ValueKey('study-practice-continue')))
              .height,
          greaterThanOrEqualTo(48),
        );
      }
    },
  );
}

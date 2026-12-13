part of '../ui_smoke_test.dart';

void _registerToolboxCases() {
  testWidgets('toolbox bar reserves the gesture inset only once', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 667));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.padding = FakeViewPadding(
      bottom: 24 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetPadding);
    final state = _FakeAppState.sample(
      uiLanguage: 'en',
      startupPage: AppHomeTab.toolbox,
    );
    await _pumpAppShell(tester, state: state);
    final bar = tester.getRect(find.byType(NavigationBar));
    final chrome = tester.getRect(
      find.byKey(const ValueKey('app-shell-bottom-navigation-chrome')),
    );
    expect(bar.top, chrome.top);
    expect(bar.bottom, chrome.bottom);
    expect(bar.height, greaterThan(80));
    final target = find.byType(NavigationDestination).at(3);
    final icon = find.descendant(of: target, matching: find.byType(Icon)).first;
    expect(tester.getRect(icon).top, greaterThanOrEqualTo(chrome.top));
  });

  testWidgets('toolbox undo restores a shortcut at its previous index', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 667));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final state = _FakeAppState.sample(uiLanguage: 'en');
    final pins = [
      ModuleIds.toolboxLifeTools,
      ModuleIds.toolboxHumanTests,
      ModuleIds.toolboxSleepAssistant,
    ];
    state.setToolboxQuickEntries(pins);
    await _pumpPage(tester, state: state, child: const ToolboxPage());
    await tester.tap(find.text('Customize'));
    await tester.pumpAndSettle();
    final hide = find.byKey(
      const ValueKey('toolbox_remove_toolbox.human_tests'),
    );
    await tester.scrollUntilVisible(
      hide,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(hide);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide').last);
    await tester.pumpAndSettle();
    expect(state.toolboxLayoutState.quick, [pins.first, pins.last]);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(state.toolboxLayoutState.quick, pins);
    expect(state.toolboxLayoutState.hidden, isEmpty);
  });

  testWidgets('toolbox bead swipe advances once without scrolling the page', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 667));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final entry = flattenToolboxEntries(
      buildAllToolboxSections(AppI18n('en')),
    ).singleWhere((entry) => entry.moduleId == ModuleIds.toolboxPrayerBeads);
    await _pumpPage(
      tester,
      state: _FakeAppState.sample(uiLanguage: 'en'),
      child: entry.pageBuilder(),
    );
    final stage = find.byKey(const Key('prayer-beads-stage'));
    final undo = find.byKey(const Key('prayer-beads-undo'));
    expect(tester.widget<FilledButton>(undo).onPressed, isNull);
    await tester.ensureVisible(stage);
    await tester.pumpAndSettle();
    final scroll = Scrollable.of(tester.element(stage)).position;
    final offset = scroll.pixels;
    final top = tester.getTopLeft(stage).dy;
    await tester.timedDrag(
      stage,
      const Offset(0, -165),
      const Duration(milliseconds: 340),
    );
    await tester.pumpAndSettle();
    expect(scroll.pixels, offset);
    expect(tester.getTopLeft(stage).dy, closeTo(top, 1));
    expect(tester.widget<FilledButton>(undo).onPressed, isNotNull);
    await tester.ensureVisible(undo);
    await tester.pumpAndSettle();
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(undo).onPressed, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('toolbox life search trims input and clears the visible field', (
    tester,
  ) async {
    final state = _FakeAppState.sample(uiLanguage: 'en');
    await _pumpPage(tester, state: state, child: const LifeToolsHubPage());
    final search = find.byKey(const ValueKey('life_tools_search_field'));
    await tester.ensureVisible(search);
    await tester.enterText(search, 'date');
    await tester.pumpAndSettle();
    final nameMatch = find.byKey(
      const ValueKey('life_tool_card_date_calculator'),
    );
    final summaryMatch = find.byKey(const ValueKey('life_tool_card_bio_clock'));
    expect(
      tester.getTopLeft(nameMatch).dy,
      lessThan(tester.getTopLeft(summaryMatch).dy),
    );
    await tester.tap(nameMatch);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller!.text, 'date');
    await tester.enterText(search, '   ADVANCED_calculator   ');
    await tester.pumpAndSettle();
    expect(find.text('Advanced scientific calculator'), findsOneWidget);
    final clear = find.descendant(
      of: search,
      matching: find.byIcon(Icons.clear_rounded),
    );
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    expect(clear, findsNothing);
  });

  testWidgets(
    'toolbox sleep timer survives dismissal and keeps selected duration',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 667));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final state = _FakeAppState.sample(uiLanguage: 'en');
      await _pumpPage(tester, state: state, child: const SoothingMusicV2Page());
      Future<void> open() async {
        await tester.tap(find.byTooltip('Sleep timer'));
        await tester.pumpAndSettle();
      }

      await open();
      await tester.tap(find.text('10 min'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      await open();
      final option = find.widgetWithText(ListTile, '10 min');
      expect(tester.widget<ListTile>(option).selected, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await open();
      expect(tester.widget<ListTile>(option).selected, isTrue);
      await tester.tap(find.widgetWithText(ListTile, 'Off'));
      await tester.pumpAndSettle();
      await open();
      expect(
        tester.widget<ListTile>(find.widgetWithText(ListTile, 'Off')).selected,
        isTrue,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    },
  );

  testWidgets('toolbox saving shortcuts keeps pin order and disabled tools', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 667));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final state = _FakeAppState.sample(uiLanguage: 'en');
    final pins = [
      ModuleIds.toolboxBreathing,
      ModuleIds.toolboxLifeTools,
      ModuleIds.toolboxHumanTests,
    ];
    state.setToolboxQuickEntries(pins);
    state.setModuleEnabled(ModuleIds.toolboxLifeTools, false);
    await _pumpPage(tester, state: state, child: const ToolboxPage());
    await tester.tap(
      find.byKey(const ValueKey('toolbox_manage_quick_entries')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Life Tools'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('toolbox_save_quick_entries')).hitTestable(),
    );
    await tester.pumpAndSettle();
    expect(state.toolboxLayoutState.quick, pins);
    state.setModuleEnabled(ModuleIds.toolboxLifeTools, true);
    await tester.pumpAndSettle();
    expect(find.text('Life Tools'), findsNWidgets(2));
  });

  for (final language in AppI18n.supportedLanguages) {
    testWidgets('toolbox home supports large text in $language', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(375, 667));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final state = _FakeAppState.sample(uiLanguage: language);
      await _pumpPage(
        tester,
        state: state,
        locale: Locale(language),
        child: const ToolboxPage(),
      );
      final entries = flattenToolboxEntries(
        buildAllToolboxSections(AppI18n(language)),
      );
      for (final entry in entries) {
        expect(find.text(entry.title), findsOneWidget);
        expect(find.text(entry.subtitle), findsOneWidget);
      }
      await tester.tap(
        find.byKey(const ValueKey('toolbox_manage_quick_entries')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('toolbox_save_quick_entries')).hitTestable(),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(state.toolboxLayoutState.quick, isEmpty);
    });
  }
  for (final language in AppI18n.supportedLanguages) {
    for (final id in ModuleIds.toolboxModules) {
      testWidgets('toolbox large text $language opens $id', (tester) async {
        await tester.binding.setSurfaceSize(const Size(375, 667));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final state = _FakeAppState.sample(uiLanguage: language);
        final entry = flattenToolboxEntries(
          buildAllToolboxSections(AppI18n(language)),
        ).singleWhere((entry) => entry.moduleId == id);
        await _pumpPage(
          tester,
          state: state,
          locale: Locale(language),
          settle: false,
          child: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.4)),
              child: entry.pageBuilder(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(entry.pageBuilder().runtimeType), findsOneWidget);
        if (id == ModuleIds.toolboxSchulteGrid) {
          for (var cell = 1; cell <= 25; cell++) {
            expect(
              find.byKey(Key('schulte-cell-$cell')).hitTestable(),
              findsOneWidget,
            );
          }
        }

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      });
    }
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/play_config.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/toolbox_human_tests.dart';
import 'package:vocabulary_sleep_app/src/ui/theme/app_theme.dart';

Future<void> _open(
  WidgetTester tester,
  Widget page, {
  Size size = const Size(375, 667),
  String language = 'en',
  double scale = 1.4,
}) async {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (_) async => null,
  );
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(language),
      supportedLocales: [Locale(language)],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildAppTheme(PlayConfig.defaults.appearance),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          padding: const EdgeInsets.only(top: 24, bottom: 24),
        ),
        child: child!,
      ),
      home: page,
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  const pages = <Widget>[
    ReactionTestPage(),
    NumberMemoryTestPage(),
    ChimpTestPage(),
    TypingTestPage(),
    VisualMemoryTestPage(),
    VisualSearchTestPage(),
    AimTestPage(),
    ColorVisionTestPage(),
    AuditoryReactionTestPage(),
    AcousticExperimentTestPage(),
    StroopTestPage(),
    VerbalMemoryTestPage(),
    SequenceMemoryTestPage(),
    LuckTestPage(),
    TapSpeedTestPage(),
    TimePerceptionTestPage(),
    CalculationTestPage(),
    DynamicVisionTestPage(),
    DualTaskSwitchTestPage(),
    SustainedAttentionTestPage(),
  ];
  for (final page in pages) {
    testWidgets('${page.runtimeType} on a small screen with large text', (
      tester,
    ) async {
      await _open(tester, page, language: 'de');
      final options = find.byKey(const ValueKey('human_page_options'));
      final groups = find.byKey(const ValueKey('human_settings_group'));
      expect(groups, findsWidgets);
      for (final panel in tester.widgetList<Material>(groups)) {
        expect(panel.type, MaterialType.transparency);
        expect(panel.shape, isNull);
      }
      final choices = find.byType(ChoiceChip);
      expect(
        find.descendant(of: groups, matching: choices).evaluate().length,
        choices.evaluate().length,
        reason: 'Mode and difficulty belong to settings, even below the fold',
      );
      expect(choices.hitTestable(), findsNothing);
      await tester.tap(options);
      await tester.pumpAndSettle();
      expect(
        find.byIcon(Icons.expand_less_rounded).hitTestable(),
        findsWidgets,
      );
      await tester.tap(options);
      await tester.pumpAndSettle();
      final toggle = find.byKey(const ValueKey('human_fullscreen'));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('human_focus_options')), findsOneWidget);
      tester.view.physicalSize = const Size(667, 375);
      await tester.pumpAndSettle();
      final focusedOptions = find.byKey(const ValueKey('human_focus_options'));
      await tester.tap(focusedOptions);
      await tester.pumpAndSettle();
      expect(
        find.byIcon(Icons.expand_less_rounded).hitTestable(),
        findsWidgets,
      );
      await tester.tap(focusedOptions);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('human_focus_options')), findsNothing);
      expect(toggle, findsOneWidget);
    });
  }
  testWidgets(
    'attention options follow actions, open from the toolbar and return to the stage',
    (tester) async {
      await _open(tester, const SustainedAttentionTestPage());
      final header = find.text('Attention settings');
      final mode = find.widgetWithText(ChoiceChip, 'n-back');
      final options = find.byKey(const ValueKey('human_page_options'));
      expect(
        tester.getTopLeft(header).dy,
        greaterThan(tester.getBottomLeft(find.text('Stop')).dy),
      );
      expect(mode.hitTestable(), findsNothing);
      await tester.tap(options);
      await tester.pumpAndSettle();
      expect(header.hitTestable(), findsOneWidget);
      final container = tester.widget<Material>(
        find.ancestor(of: header, matching: find.byType(Material)).first,
      );
      expect(container.type, MaterialType.transparency);
      expect(container.shape, isNull);
      expect(mode.hitTestable(), findsOneWidget);
      expect(ChipTheme.of(tester.element(mode)).side, BorderSide.none);
      await tester.tap(mode);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(mode).selected, isTrue);
      await tester.tap(options);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(header).dy, greaterThan(560));
      expect(find.text('Next: tap only on X'), findsNothing);
      expect(
        find.textContaining('1 step(s) back').hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('human_fullscreen')));
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      final toggle = find.byKey(const ValueKey('human_focus_options'));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(mode.hitTestable(), findsOneWidget);
      expect(tester.widget<ChoiceChip>(mode).selected, isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      expect(find.text('Start').hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'search opens the named challenge, keeps the query and clears safely',
    (tester) async {
      await _open(tester, const HumanTestsToolPage(), language: 'zh');
      expect(find.text('趣味测试'), findsOneWidget);
      final field = find.byKey(const ValueKey('human_search'));
      await tester.enterText(field, '拖动');
      await tester.pumpAndSettle();
      final match = find.byKey(const ValueKey('human_match_fine_drag'));
      expect(match.hitTestable(), findsOneWidget);
      await tester.tap(match);
      await tester.pumpAndSettle();
      expect(find.byType(FineDragTrackingTestPage), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(match, findsOneWidget);
      await tester.enterText(field, 'no-such-game-zzz');
      await tester.pumpAndSettle();
      expect(find.text('没有找到匹配的挑战，试试换个关键词。'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.clear_rounded));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('human_tests_entry_reaction')),
        findsOneWidget,
      );
    },
  );

  for (final mode in ['Direction', 'Color match']) {
    testWidgets('landscape $mode keeps the cue and all choices in reach', (
      tester,
    ) async {
      await _open(tester, const ReactionTestPage(), scale: 1.3);
      await tester.tap(find.byKey(const ValueKey('human_page_options')));
      await tester.pumpAndSettle();
      final heading = find.text('Reaction settings');
      final top = tester.getTopLeft(heading).dy;
      await tester.tap(find.text(mode));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(heading).dy, closeTo(top, 1));
      final active = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, mode),
      );
      expect(active.selected, isTrue);
      expect(active.avatar, isNull, reason: 'Leave the checkmark unobstructed');

      await tester.tap(find.byKey(const ValueKey('human_fullscreen')));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(667, 375);
      await tester.pumpAndSettle();
      final stage = find.byKey(const ValueKey('reaction_stage'));
      expect(stage.hitTestable(), findsOneWidget);
      expect(tester.getRect(stage).bottom, lessThanOrEqualTo(351));
      final labels = mode == 'Direction'
          ? ['↑', '→', '↓', '←']
          : ['Red', 'Blue', 'Green', 'Yellow', 'Purple'];
      for (final label in labels) {
        final choice = find.widgetWithText(FilledButton, label);

        expect(choice.hitTestable(), findsOneWidget, reason: label);
        expect(
          tester.getCenter(choice).dx,
          greaterThan(tester.getRect(stage).right),
        );
      }
      await tester.tap(find.widgetWithText(FilledButton, labels.first));
      await tester.pump();
      expect(
        find.text(mode == 'Direction' ? 'Wait for arrow' : 'Wait for color'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets(
    'one held pointer owns the signal and fullscreen preserves completed trials',
    (tester) async {
      await _open(tester, const ReactionTestPage());
      final toggle = find.byKey(const ValueKey('human_fullscreen'));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final stage = find.byKey(const ValueKey('reaction_stage'));
      final center = tester.getCenter(stage);
      final first = await tester.startGesture(center, pointer: 1);
      final second = await tester.startGesture(center, pointer: 2);
      await second.up();
      await tester.pump();
      expect(find.text('0/5'), findsOneWidget);
      await first.cancel();
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('0/5'), findsOneWidget);
      await tester.tap(stage);
      await tester.pumpAndSettle();
      expect(find.text('1/5'), findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('1/5'), findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      for (var i = 1; i < 5; i++) {
        await tester.tap(stage);
        await tester.pumpAndSettle();
      }
      final dialog = find.byKey(const ValueKey('human_dialog_surface'));
      expect(tester.getSize(dialog).width, closeTo(351, .1));
      expect(
        find.descendant(of: dialog, matching: find.text('Median reaction')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('5/5')),
        findsOneWidget,
      );
      tester.view.physicalSize = const Size(720, 320);
      await tester.pumpAndSettle();
      expect(tester.getSize(dialog).width, 600);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
    },
  );

  testWidgets(
    'tap speed resets changed options, counts one hit per beat and reports once',
    (tester) async {
      await _open(tester, const TapSpeedTestPage(), scale: 1);
      await tester.tap(find.byKey(const ValueKey('human_page_options')));
      await tester.pumpAndSettle();
      final mode = find.widgetWithText(ChoiceChip, 'Rhythm hit');
      await tester.ensureVisible(mode);
      await tester.tap(mode);
      await tester.pumpAndSettle();
      final duration = tester.widget<Slider>(find.byType(Slider).first);
      duration.onChanged!(5);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('human_fullscreen')));
      await tester.pumpAndSettle();
      expect(find.text('5.00 s'), findsOneWidget);
      final start = find.text('Start challenge');
      await tester.ensureVisible(start);
      await tester.pumpAndSettle();
      await tester.tap(start);
      await tester.pump();
      final activeTile = find.byIcon(Icons.ads_click_rounded);
      final point = tester.getCenter(activeTile);
      await tester.tapAt(point);
      await tester.pump();
      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('2.0'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 4500));
      await tester.pumpAndSettle();
      expect(find.text('Tap speed report'), findsOneWidget);
      expect(find.text('1/10'), findsOneWidget);
      expect(find.text('1/1'), findsOneWidget);
    },
  );

  testWidgets('moving aim updates the target without rebuilding settings', (
    tester,
  ) async {
    await _open(
      tester,
      const AimTestPage(),
      size: const Size(390, 920),
      scale: 1,
    );
    final options = find.byKey(const ValueKey('human_page_options'));
    await tester.tap(options);
    await tester.pumpAndSettle();
    final mode = find.widgetWithText(ChoiceChip, 'Moving');
    await tester.tap(mode);
    await tester.pumpAndSettle();
    await tester.tap(options);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Start').first);
    await tester.pump();
    final config = tester.widget<ChoiceChip>(mode);
    expect(config.selected, isTrue);
    final marker = find.byKey(const ValueKey('aim_real_target_marker'));
    final initial = tester.getCenter(marker);
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getCenter(marker), isNot(initial));
    expect(tester.widget<ChoiceChip>(mode), same(config));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final handEye in [true, false]) {
    testWidgets(
      'landscape coordination settings use the safe width (touch: $handEye)',
      (tester) async {
        await _open(
          tester,
          handEye
              ? const HandEyeCoordinationTestPage()
              : const JoystickHandEyeCoordinationTestPage(),
          size: const Size(667, 320),
          language: 'ru',
        );
        await tester.tap(find.byIcon(Icons.fullscreen_rounded).first);
        await tester.pumpAndSettle();
        final settings = find.byKey(
          ValueKey(
            handEye
                ? 'hand_eye_fullscreen_settings_button'
                : 'joystick_fullscreen_settings_button',
          ),
        );
        await tester.tap(settings);
        await tester.pumpAndSettle();
        final surface = find.byKey(const ValueKey('human_dialog_surface'));
        expect(tester.getSize(surface).width, 600);
        tester.view.physicalSize = const Size(320, 600);
        await tester.pumpAndSettle();
        expect(tester.getSize(surface).width, 296);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(settings.hitTestable(), findsOneWidget);
      },
    );
  }
}

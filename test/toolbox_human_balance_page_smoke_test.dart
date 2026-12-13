import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:vocabulary_sleep_app/src/models/play_config.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/toolbox_human_tests.dart';
import 'package:vocabulary_sleep_app/src/ui/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('balance test renders on narrow screens with manual fallback', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 667));
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    _mockSystemChromeForFullscreenTest();
    addTearDown(() {
      tester.binding.setSurfaceSize(null);
    });

    try {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: buildAppTheme(PlayConfig.defaults.appearance),
          home: const BalanceTestPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Balance test'), findsOneWidget);
      expect(find.text('Manual tilt'), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
      expect(find.text('Start'), findsOneWidget);

      await tester.tap(find.text('Start'));
      await tester.pump(const Duration(milliseconds: 40));

      expect(find.textContaining('Running'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'manual drag has one owner and releases on cancel',
    (tester) async {
      await _openManual(tester, const Size(320, 568));
      final stage = find.byKey(const ValueKey('balance_stage'));
      expect(tester.getSize(stage).height, greaterThan(180));
      await tester.tap(find.text('Start'));
      await tester.pump();
      final center = tester.getCenter(stage);
      final first = await tester.startGesture(center, pointer: 1);
      await first.moveBy(const Offset(160, 0));
      await tester.pump(const Duration(milliseconds: 40));
      expect(tester.widget<Slider>(find.byType(Slider).first).value, 42);

      final extra = await tester.startGesture(center, pointer: 2);
      await extra.moveBy(const Offset(-120, -30));
      await extra.up();
      await tester.pump(const Duration(milliseconds: 40));
      expect(tester.widget<Slider>(find.byType(Slider).first).value, 42);
      await first.cancel();
      await tester.pump(const Duration(milliseconds: 40));
      expect(tester.widget<Slider>(find.byType(Slider).first).value, 0);
      expect(tester.getCenter(stage), center);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'landscape options, report and lifecycle freeze the current run',
    (tester) async {
      await _openManual(tester, const Size(568, 320));
      expect(
        tester.getSize(find.byKey(const ValueKey('balance_stage'))).height,
        greaterThan(180),
      );
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('balance_goal_15')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final progress = find.byType(LinearProgressIndicator);
      double elapsedFraction() =>
          tester.widget<LinearProgressIndicator>(progress).value!;
      expect(elapsedFraction(), closeTo(.35 / 15, 1e-6));

      await tester.tap(find.byKey(const ValueKey('balance_report')));
      await tester.pumpAndSettle();
      expect(find.text('Time in center ring'), findsOneWidget);
      expect(find.text('Mean offset'), findsOneWidget);
      final dialog = find.byKey(const ValueKey('human_dialog_surface'));
      expect(tester.getSize(dialog).width, greaterThanOrEqualTo(520));
      await tester.pump(const Duration(seconds: 6));
      await tester.ensureVisible(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(elapsedFraction(), closeTo(.35 / 15, 1e-6));
      expect(find.text('Resume'), findsOneWidget);
      await tester.tap(find.text('Resume'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 10));
      expect(elapsedFraction(), closeTo(.5 / 15, 1e-6));
      expect(find.text('Resume'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}

Future<void> _openManual(WidgetTester tester, Size size) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(PlayConfig.defaults.appearance),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: const TextScaler.linear(1.4)),
        child: child!,
      ),
      home: const BalanceTestPage(),
    ),
  );
  await tester.pumpAndSettle();
}

void _mockSystemChromeForFullscreenTest() {
  final binding = TestDefaultBinaryMessengerBinding.instance;
  binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (_) async => null,
  );
  addTearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });
}

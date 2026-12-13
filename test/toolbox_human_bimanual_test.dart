import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/toolbox_human_tests.dart';

Finder _target(String name) => find.byKey(ValueKey('brain_split_$name'));

Future<void> _launch(
  WidgetTester tester, {
  double textScale = 1,
  bool waitForStart = true,
}) async {
  await tester.binding.setSurfaceSize(const Size(667, 320));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final messenger = TestDefaultBinaryMessengerBinding.instance;
  messenger.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (_) async => null,
  );
  addTearDown(() {
    messenger.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      theme: ThemeData.dark(useMaterial3: true),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: const BimanualCoordinationTestPage(),
    ),
  );
  await tester.pumpAndSettle();
  if (_target('fullscreen_view').evaluate().isEmpty) {
    await tester.ensureVisible(find.text('Fullscreen start'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fullscreen start'));
    await tester.pumpAndSettle();
  }
  expect(_target('fullscreen_view'), findsOneWidget);
  expect(_target('countdown'), findsOneWidget);
  if (waitForStart) {
    await tester.pump(const Duration(seconds: 3));
    expect(_target('countdown'), findsNothing);
  }
}

Finder _paddle(String side) =>
    find.descendant(of: _target('${side}_slot'), matching: _target('paddle'));

void main() {
  testWidgets(
    'a stationary 3-2-1 preview gates the first round, restart and interruptions',
    (tester) async {
      await _launch(tester, waitForStart: false);
      final overlay = _target('countdown');
      Finder number(int n) =>
          find.descendant(of: overlay, matching: find.text(n.toString()));
      expect(number(3), findsOneWidget);
      final initial = tester.getCenter(_paddle('left'));
      final held = await tester.startGesture(initial);
      await held.moveBy(const Offset(64, 0));
      await tester.pump(const Duration(seconds: 1));
      expect(number(2), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(number(1), findsOneWidget);
      expect(tester.getCenter(_paddle('left')), initial);
      expect(find.textContaining('0/12'), findsWidgets);
      await tester.tap(_target('fullscreen_reset_button'));
      await tester.pump();
      expect(number(3), findsOneWidget);
      await tester.tap(_target('fullscreen_settings_button'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 18));
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(number(3), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 20));
      expect(_target('resume_button'), findsOneWidget);
      await tester.tap(_target('resume_button'));
      await tester.pump();
      expect(number(3), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(overlay, findsNothing);
      await held.up();
      expect(find.textContaining('0/12'), findsWidgets);
      await tester.tap(_target('fullscreen_reset_button'));
      await tester.pump();
      await tester.tap(_target('fullscreen_close_button'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 20));
      expect(find.textContaining('0/12'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('each hand owns one paddle until release or cancellation', (
    tester,
  ) async {
    await _launch(tester);
    expect(find.textContaining('Instance of'), findsNothing);
    expect(
      find.descendant(
        of: _target('left_slot'),
        matching: find.textContaining(RegExp(r'^0/[1-9][0-9]*$')),
      ),
      findsOneWidget,
    );
    final left = tester.getRect(_target('left_slot'));
    final right = tester.getRect(_target('right_slot'));
    final a = await tester.startGesture(left.center, pointer: 1);
    final b = await tester.startGesture(right.center, pointer: 2);
    await a.moveBy(const Offset(-70, 0));
    await b.moveBy(const Offset(64, 0));
    await tester.pump();
    final moved = tester.getCenter(_paddle('left'));
    expect(moved.dx, lessThan(left.center.dx - 55));
    expect(
      tester.getCenter(_paddle('right')).dx,
      greaterThan(right.center.dx + 50),
    );

    final c = await tester.startGesture(left.center, pointer: 3);
    await c.moveBy(const Offset(80, 0));
    await tester.pump();
    expect(tester.getCenter(_paddle('left')), moved);
    await c.up();
    await a.cancel();
    await b.up();
    await tester.tapAt(left.center);
    await tester.pump();
    expect(tester.getCenter(_paddle('left')).dx, closeTo(left.center.dx, 1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'settings pause the timer and preserve paddle positions across fullscreen exit',
    (tester) async {
      await _launch(tester, textScale: 1.4);
      await tester.tapAt(
        tester.getCenter(_target('left_slot')) - const Offset(64, 0),
      );
      await tester.pump();
      final paddle = tester.getCenter(_paddle('left'));
      await tester.tap(_target('fullscreen_settings_button'));
      await tester.pumpAndSettle();
      final surface = find.byKey(const ValueKey('human_dialog_surface'));
      expect(tester.getSize(surface).width, greaterThanOrEqualTo(560));
      await tester.pump(const Duration(seconds: 28));
      expect(find.text('Bimanual report'), findsNothing);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(tester.getCenter(_paddle('left')), paddle);
      await tester.tap(_target('fullscreen_close_button'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 24));
      await tester.ensureVisible(find.text('Return fullscreen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Return fullscreen'));
      await tester.pumpAndSettle();
      expect(tester.getCenter(_paddle('left')), paddle);
      expect(find.textContaining('0/12'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'single-hand jump ignores cancelled charges and reports only the active side',
    (tester) async {
      await _launch(tester);
      await tester.tap(_target('fullscreen_settings_button'));
      await tester.pumpAndSettle();
      for (final item in [
        find.text('High jump').last,
        find.text('Single-side practice'),
        find.text('Right only'),
      ]) {
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(_target('countdown'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      final right = tester.getRect(_target('right_slot'));
      expect(
        right.width,
        greaterThan(tester.getSize(_target('left_slot')).width * 3),
      );
      final charge = await tester.startGesture(right.center);
      await tester.pump(const Duration(milliseconds: 80));
      await charge.cancel();
      await tester.pump();
      expect(find.text('Airborne'), findsNothing);
      await tester.pump(const Duration(seconds: 15));
      await tester.tap(_target('fullscreen_start_button'));
      await tester.pumpAndSettle();
      final dialog = find.byType(Dialog);
      expect(find.text('Bimanual report'), findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.text('Right hand')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('Left hand')),
        findsNothing,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('0/1')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('In sync')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'interruptions require resuming and stopping skips an unfinished pair',
    (tester) async {
      await _launch(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 25));
      expect(_target('resume_button'), findsOneWidget);
      await tester.tap(_target('resume_button'));
      await tester.pump();
      expect(_target('resume_button'), findsNothing);
      await tester.tap(_target('fullscreen_start_button'));
      await tester.pumpAndSettle();
      expect(find.text('Bimanual report'), findsNothing);
      expect(find.textContaining('0/12'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

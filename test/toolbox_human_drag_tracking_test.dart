import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/play_config.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/toolbox_human_tests.dart';
import 'package:vocabulary_sleep_app/src/ui/theme/app_theme.dart';

Finder _key(String value) => find.byKey(ValueKey(value));

Rect _board(WidgetTester tester) =>
    tester.getRect(_key('fine-drag-track-stage'));

String _progress(WidgetTester tester) =>
    tester.widget<Text>(_key('fine-drag-progress')).data!;

Future<void> _open(WidgetTester tester) async {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (_) async => null,
  );
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  await tester.binding.setSurfaceSize(const Size(360, 640));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      theme: buildAppTheme(PlayConfig.defaults.appearance),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: const TextScaler.linear(1.4)),
        child: child!,
      ),
      home: const FineDragTrackingTestPage(),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _playWave(WidgetTester tester, int rounds) async {
  await _open(tester);
  await _choose(tester, _key('human_fullscreen'));
  await _choose(tester, _key('fine-drag-settings'));
  await _choose(tester, find.text('Wave'));
  await _choose(tester, _key('fine-drag-choice-$rounds'));
  await _choose(tester, find.text('OK'));
}

// Standard wave, 28 dp lane. Drive the public pointer surface, including turns.
Offset _wave(Rect board, int node, {bool mirrored = false}) {
  final fraction = node / 48;
  return Offset(
    board.left + 28 + (board.width - 56) * fraction,
    board.center.dy +
        (mirrored ? -1 : 1) *
            (board.height - 40) *
            0.245 *
            math.sin(3 * math.pi * fraction),
  );
}

Future<TestGesture> _trace(
  WidgetTester tester,
  int from,
  int through, {
  bool mirrored = false,
}) async {
  final board = _board(tester);
  final drag = await tester.startGesture(
    _wave(board, from, mirrored: mirrored),
  );
  for (int i = from + 1; i <= through; i++) {
    await drag.moveTo(_wave(board, i, mirrored: mirrored));
    await tester.pump(const Duration(milliseconds: 12));
  }
  return drag;
}

void main() {
  testWidgets(
    'a tap at the finish or a discontinuous jump never completes a drag',
    (tester) async {
      await _open(tester);
      final board = _board(tester);
      final start = board.centerLeft + const Offset(28, 0);
      final finish = board.centerRight - const Offset(28, 0);
      expect(board.bottom, lessThan(640));
      await tester.tapAt(finish);
      await tester.pump();
      expect(_progress(tester), '0%');
      final drag = await tester.startGesture(start);
      await drag.moveTo(finish);
      await tester.pump();
      expect(_progress(tester), '0%');
      expect(
        find.text('Return to the arrow along the red line.'),
        findsOneWidget,
      );
      await drag.moveTo(board.bottomCenter + const Offset(0, 10));
      await drag.moveTo(start);
      await drag.up();
      await tester.pump();
      expect(_progress(tester), '0%');
      expect(_board(tester).top, closeTo(board.top, 0.01));
      expect(find.byType(Dialog), findsNothing);
    },
  );

  testWidgets(
    'one finger owns the drag and cancellation preserves a resizable checkpoint',
    (tester) async {
      await _playWave(tester, 1);
      final primary = await _trace(tester, 0, 16);
      final progress = _progress(tester);
      expect(progress, '33%');
      final second = await tester.startGesture(_wave(_board(tester), 16));
      await second.moveTo(_wave(_board(tester), 19));
      await second.up();
      await tester.pump();
      expect(_progress(tester), progress);
      await primary.cancel();
      await tester.pumpAndSettle();
      expect(find.text('Paused. Drag the arrow to continue.'), findsOneWidget);
      await tester.binding.setSurfaceSize(const Size(640, 320));
      await tester.pumpAndSettle();
      expect(_progress(tester), progress);
      final resumed = await _trace(tester, 16, 48);
      await resumed.up();
      await tester.pumpAndSettle();
      expect(_progress(tester), '100%');
      expect(find.text('Drag tracking report'), findsOneWidget);
      expect(_key('fine-drag-round-0'), findsOneWidget);
      expect(find.textContaining('Pauses 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _choose(tester, find.text('OK'));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_key('fine-drag-fullscreen'), findsNothing);
      expect(_progress(tester), '100%');
      await _choose(tester, _key('fine-drag-report'));
      expect(_key('fine-drag-round-0'), findsOneWidget);
    },
  );

  testWidgets(
    'a held pointer cannot auto-start the next round, early stop reports only completed runs',
    (tester) async {
      await _playWave(tester, 2);
      final first = await _trace(tester, 0, 48);
      await tester.pump(const Duration(milliseconds: 720));
      expect(_progress(tester), '0%');
      await first.moveTo(_wave(_board(tester), 12, mirrored: true));
      await first.up();
      await tester.pump();
      expect(_progress(tester), '0%');
      final next = await _trace(tester, 0, 12, mirrored: true);
      await next.up();
      await tester.pump();
      expect(_progress(tester), '25%');
      await _choose(tester, _key('fine-drag-reset'));
      expect(find.text('Drag tracking report'), findsOneWidget);
      expect(_key('fine-drag-round-0'), findsOneWidget);
      expect(_key('fine-drag-round-1'), findsNothing);
      expect(find.text('1/2'), findsWidgets);
    },
  );
}

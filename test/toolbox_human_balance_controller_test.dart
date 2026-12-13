import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/services/toolbox_human_balance_controller.dart';

void main() {
  group('ToolboxHumanBalanceController', () {
    test('start gives the ball a bounded random impulse', () {
      final controller = ToolboxHumanBalanceController(random: math.Random(7));

      controller.start();

      expect(controller.state.running, isTrue);
      expect(controller.state.fallen, isFalse);
      expect(controller.state.initialImpulse, greaterThanOrEqualTo(0.08));
      expect(controller.state.initialImpulse, lessThanOrEqualTo(0.15));
      expect(
        math.sqrt(
          controller.state.vx * controller.state.vx +
              controller.state.vy * controller.state.vy,
        ),
        closeTo(controller.state.initialImpulse, 0.0001),
      );
    });

    test('tilt accelerates the ball and tracks max offset', () {
      final controller = ToolboxHumanBalanceController(random: math.Random(1))
        ..start();

      for (var i = 0; i < 30; i += 1) {
        controller.tick(dtSeconds: 1 / 60, tiltXDegrees: 25, tiltYDegrees: -10);
      }

      expect(controller.state.elapsedSeconds, closeTo(0.5, 0.001));
      expect(controller.state.currentOffset, greaterThan(0));
      expect(
        controller.state.maxOffset,
        greaterThanOrEqualTo(controller.state.currentOffset),
      );
      expect(controller.state.maxTiltMagnitude, greaterThan(0));
      expect(controller.state.maxTiltMagnitude, lessThanOrEqualTo(42));
    });

    test('falling off the platform ends the run', () {
      final controller = ToolboxHumanBalanceController(random: math.Random(3))
        ..start();

      for (var i = 0; i < 300 && controller.state.running; i += 1) {
        controller.tick(dtSeconds: 1 / 60, tiltXDegrees: 42, tiltYDegrees: 0);
      }

      expect(controller.state.fallen, isTrue);
      expect(controller.state.running, isFalse);
      expect(controller.state.maxOffset, greaterThan(1));
      expect(controller.state.elapsedSeconds, greaterThan(0));
    });

    test('sustained tilt caps ball speed', () {
      final controller = ToolboxHumanBalanceController(random: math.Random(9))
        ..start();

      for (var i = 0; i < 180 && controller.state.running; i += 1) {
        controller.tick(dtSeconds: 1 / 60, tiltXDegrees: 42, tiltYDegrees: 42);
        final speed = math.sqrt(
          controller.state.vx * controller.state.vx +
              controller.state.vy * controller.state.vy,
        );
        expect(
          speed,
          lessThanOrEqualTo(ToolboxHumanBalanceController.maxBallSpeed + 1e-9),
        );
      }
    });

    test('gravity conversion clamps tilt to the phone handhold limit', () {
      final tilt = ToolboxHumanBalanceController.tiltFromGravity(
        x: -20,
        y: 20,
        z: 1,
      );

      expect(tilt.xDegrees, lessThanOrEqualTo(42));
      expect(tilt.yDegrees, lessThanOrEqualTo(42));
      expect(tilt.magnitudeDegrees, greaterThan(0));
    });

    test('sensor axes match the screen in portrait and both landscapes', () {
      final upright = ToolboxBalanceCalibration(x: 0, y: 4, z: 9);
      final left = ToolboxBalanceCalibration(x: 4, y: 0, z: 9, landscape: true);
      final right = ToolboxBalanceCalibration(
        x: -4,
        y: 0,
        z: 9,
        landscape: true,
      );
      final portrait = upright.read(-2, 4, 9);
      expect(portrait.xDegrees, greaterThan(0));
      expect(portrait.yDegrees, closeTo(0, 1e-8));
      expect(left.read(4, 2, 9).xDegrees, closeTo(portrait.xDegrees, 1e-8));
      expect(right.read(-4, -2, 9).xDegrees, closeTo(portrait.xDegrees, 1e-8));
      expect(left.read(6, 0, 9).yDegrees, greaterThan(0));
      expect(right.read(-6, 0, 9).yDegrees, greaterThan(0));
    });

    test('a steep grip is neutral before the relative tilt is clamped', () {
      final grip = ToolboxBalanceCalibration(x: 0, y: 9, z: 3);
      expect(grip.read(0, 9, 3).magnitudeDegrees, closeTo(0, 1e-9));
      expect(grip.read(0, 9, 1).yDegrees, inInclusiveRange(10, 14));
      expect(grip.read(0, 0, 9).yDegrees, -42);
    });

    test('a timed run clips the last frame and freezes its report', () {
      final controller = ToolboxHumanBalanceController(random: math.Random(8))
        ..start(targetSeconds: 1);
      final initialWind = controller.state.windAngle!;
      controller.tick(dtSeconds: .73, tiltXDegrees: 0, tiltYDegrees: 0);
      expect(controller.state.elapsedSeconds, closeTo(.73, 1e-9));
      expect(controller.state.windAngle!, greaterThan(initialWind));
      controller.tick(dtSeconds: .5, tiltXDegrees: 0, tiltYDegrees: 0);
      final result = controller.state;
      expect(result.completed, isTrue);
      expect(result.elapsedSeconds, 1);
      expect(result.fallen, isFalse);
      expect(result.running, isFalse);
      expect(result.centerPercent, closeTo(100, 1e-8));
      expect(result.meanOffsetPercent, greaterThan(0));
      expect(result.meanOffsetPercent, lessThan(result.maxOffsetPercent));
      controller.tick(dtSeconds: .5, tiltXDegrees: 40, tiltYDegrees: 40);
      expect(controller.state, same(result));
    });

    test('a fall ends a timed run, free practice has no sustained wind', () {
      final controller = ToolboxHumanBalanceController(random: math.Random(2))
        ..start(targetSeconds: 15);
      for (var i = 0; i < 15 && controller.state.running; i++) {
        controller.tick(dtSeconds: 1, tiltXDegrees: 0, tiltYDegrees: 0);
      }
      expect(controller.state.fallen, isTrue);
      expect(controller.state.completed, isFalse);
      expect(controller.state.centerPercent, inExclusiveRange(0, 100));
      controller.start();
      expect(controller.state.windAngle, isNull);
      expect(controller.state.targetSeconds, isNull);
      expect(controller.state.centerPercent, 0);
      for (var i = 0; i < 20; i++) {
        controller.tick(dtSeconds: 1, tiltXDegrees: 0, tiltYDegrees: 0);
      }
      expect(controller.state.running, isTrue);
      expect(controller.state.centerPercent, closeTo(100, 1e-8));
    });

    test('invalid readings cannot corrupt the next good frame', () {
      final controller = ToolboxHumanBalanceController()..start();
      controller.tick(dtSeconds: double.nan, tiltXDegrees: 0, tiltYDegrees: 0);
      expect(controller.state.elapsedSeconds, 0);
      controller.tick(
        dtSeconds: .1,
        tiltXDegrees: double.nan,
        tiltYDegrees: double.infinity,
      );
      expect(controller.state.maxTiltMagnitude, 0);
      expect(controller.state.x.isFinite, isTrue);
      expect(controller.state.y.isFinite, isTrue);
    });

    test('reset clears previous result', () {
      final controller = ToolboxHumanBalanceController(random: math.Random(5))
        ..start();
      controller.tick(dtSeconds: 0.1, tiltXDegrees: 20, tiltYDegrees: 0);

      controller.reset();

      expect(controller.state.elapsedSeconds, 0);
      expect(controller.state.maxOffset, 0);
      expect(controller.state.running, isFalse);
      expect(controller.state.fallen, isFalse);
    });
  });
}

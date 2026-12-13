part of 'toolbox_human_tests.dart';

class _BalanceStagePainter extends CustomPainter {
  const _BalanceStagePainter({
    required this.state,
    required this.tiltX,
    required this.tiltY,
    required this.accent,
    required this.origin,
    required this.radius,
  });

  final ToolboxHumanBalanceState state;
  final double tiltX;
  final double tiltY;
  final Color accent;
  final Offset? origin;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFF13231F), Color(0xFF08100F)],
        ).createShader(bounds),
    );
    final ambientPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = accent.withValues(alpha: 0.10);
    for (var index = 0; index < 5; index += 1) {
      final inset = 22.0 + index * math.min(size.width, size.height) * 0.09;
      if (inset * 2 > size.shortestSide) break;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          bounds.deflate(inset),
          Radius.circular(34 + index * 18),
        ),
        ambientPaint..color = accent.withValues(alpha: 0.12 - index * 0.018),
      );
    }

    final center = Offset(size.width / 2, size.height * .47);
    final halfWidth = math.min(size.width * .41, size.height * .46);
    const limit = ToolboxHumanBalanceController.maxTiltDegrees;
    final halfHeight = halfWidth * (.67 - .12 * tiltY / limit);
    final slope = halfWidth * .12 * tiltX / limit;
    final skew = halfWidth * .05 * tiltY / limit;
    final topLeft = center + Offset(-halfWidth + skew, -halfHeight - slope);
    final topRight = center + Offset(halfWidth - skew, -halfHeight + slope);
    final bottomRight = center + Offset(halfWidth + skew, halfHeight + slope);
    final bottomLeft = center + Offset(-halfWidth - skew, halfHeight - slope);
    final topPath = Path()
      ..moveTo(topLeft.dx, topLeft.dy)
      ..lineTo(topRight.dx, topRight.dy)
      ..lineTo(bottomRight.dx, bottomRight.dy)
      ..lineTo(bottomLeft.dx, bottomLeft.dy)
      ..close();
    final sideDepth = halfWidth * .16;
    final sidePath = Path()
      ..moveTo(bottomLeft.dx, bottomLeft.dy)
      ..lineTo(bottomRight.dx, bottomRight.dy)
      ..lineTo(bottomRight.dx, bottomRight.dy + sideDepth)
      ..lineTo(bottomLeft.dx, bottomLeft.dy + sideDepth)
      ..close();

    canvas.drawPath(
      topPath.shift(const Offset(0, 20)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.34)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 24),
    );
    canvas.drawPath(
      topPath.shift(const Offset(0, 6)),
      Paint()
        ..color = accent.withValues(alpha: 0.22)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
    );
    canvas.drawPath(
      sidePath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            accent.withValues(alpha: 0.42),
            const Color(0xFF07110F),
          ],
        ).createShader(sidePath.getBounds()),
    );
    canvas.drawPath(
      topPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            accent.withValues(alpha: 0.78),
            const Color(0xFF284B43),
            const Color(0xFF11221E),
          ],
        ).createShader(topPath.getBounds()),
    );

    final edgeFactor =
        ((state.currentOffset - 0.72) /
                (ToolboxHumanBalanceController.fallLimit - 0.72))
            .clamp(0, 1)
            .toDouble();
    if (edgeFactor > 0) {
      canvas.drawPath(
        topPath,
        Paint()
          ..color = Color.lerp(
            Colors.transparent,
            const Color(0xFFFFB86C),
            edgeFactor * 0.42,
          )!,
      );
    }

    final edgePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = state.fallen ? 4 : 2.2 + edgeFactor * 1.4
      ..color = state.fallen
          ? const Color(0xFFFF7A7A)
          : Color.lerp(
              Colors.white.withValues(alpha: 0.34),
              const Color(0xFFFFC078),
              edgeFactor,
            )!;
    canvas.drawPath(topPath, edgePaint);

    final gridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: 0.13);
    for (final t in const <double>[0.25, 0.5, 0.75]) {
      canvas.drawLine(
        _lerp(topLeft, topRight, t),
        _lerp(bottomLeft, bottomRight, t),
        gridPaint,
      );
      canvas.drawLine(
        _lerp(topLeft, bottomLeft, t),
        _lerp(topRight, bottomRight, t),
        gridPaint,
      );
    }

    final centerPoint = _projectOnPlatform(
      x: 0,
      y: 0,
      topLeft: topLeft,
      topRight: topRight,
      bottomRight: bottomRight,
      bottomLeft: bottomLeft,
    );
    const centerRadius = ToolboxHumanBalanceController.centerRadius;
    final ring = Path();
    for (var index = 0; index < 48; index++) {
      final angle = index * math.pi / 24;
      final point = _projectOnPlatform(
        x: centerRadius * math.cos(angle),
        y: centerRadius * math.sin(angle),
        topLeft: topLeft,
        topRight: topRight,
        bottomRight: bottomRight,
        bottomLeft: bottomLeft,
      );
      if (index == 0) {
        ring.moveTo(point.dx, point.dy);
      } else {
        ring.lineTo(point.dx, point.dy);
      }
    }
    ring.close();
    final inside =
        state.x * state.x + state.y * state.y <= centerRadius * centerRadius;
    canvas.drawPath(
      ring,
      Paint()..color = accent.withValues(alpha: inside ? .22 : .08),
    );
    canvas.drawPath(
      ring,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = inside ? 2.4 : 1.8
        ..color = inside ? accent : Colors.white60,
    );
    _drawTiltDirection(
      canvas: canvas,
      center: centerPoint,
      halfWidth: halfWidth,
      halfHeight: halfHeight,
    );

    final ballPoint = _projectOnPlatform(
      x: state.x.clamp(-1.20, 1.20).toDouble(),
      y: state.y.clamp(-1.20, 1.20).toDouble(),
      topLeft: topLeft,
      topRight: topRight,
      bottomRight: bottomRight,
      bottomLeft: bottomLeft,
    );
    if (state.currentOffset > 0.02 || state.running) {
      canvas.drawLine(
        centerPoint,
        ballPoint,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..color = Colors.white.withValues(alpha: 0.18 + edgeFactor * 0.16),
      );
    }
    final ballRadius = math.min(25.0, math.max(6.0, halfWidth * .105));
    canvas.drawOval(
      Rect.fromCenter(
        center: ballPoint + Offset(8 + tiltX * 0.08, 12 + tiltY * 0.08),
        width: ballRadius * 2.35,
        height: ballRadius * 0.82,
      ),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.30)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
    );
    canvas.drawCircle(
      ballPoint,
      ballRadius,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.35, -0.45),
          radius: 0.78,
          colors: <Color>[
            Color(0xFFFFFFFF),
            Color(0xFFD8F4EA),
            Color(0xFF56B991),
            Color(0xFF16785F),
          ],
        ).createShader(Rect.fromCircle(center: ballPoint, radius: ballRadius)),
    );
    canvas.drawCircle(
      ballPoint,
      ballRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white.withValues(alpha: 0.34),
    );
    canvas.drawCircle(
      ballPoint - Offset(ballRadius * 0.28, ballRadius * 0.32),
      ballRadius * 0.22,
      Paint()..color = Colors.white.withValues(alpha: 0.78),
    );
    if (state.windAngle case final angle?) {
      final r = math.min(20.0, size.shortestSide * .077);
      canvas.save();
      canvas.translate(size.width - r - 10, r + 10);
      canvas.rotate(angle);
      canvas.drawCircle(
        Offset.zero,
        r,
        Paint()..color = const Color(0xff3a3022),
      );
      final arrow = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0xffffc078);
      canvas.drawLine(Offset(-.6 * r, 0), Offset(.56 * r, 0), arrow);
      canvas.drawPath(
        Path()
          ..moveTo(.12 * r, -.44 * r)
          ..lineTo(.56 * r, 0)
          ..lineTo(.12 * r, .44 * r),
        arrow,
      );
      canvas.restore();
    }
    if (origin case final point?) {
      final handle = point + Offset(tiltX, tiltY) * (radius / limit);
      canvas.drawCircle(
        point,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.white38,
      );
      canvas.drawLine(
        point,
        handle,
        Paint()
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round
          ..color = Colors.white60,
      );
      canvas.drawCircle(handle, 12, Paint()..color = Colors.white70);
    }
  }

  void _drawTiltDirection({
    required Canvas canvas,
    required Offset center,
    required double halfWidth,
    required double halfHeight,
  }) {
    final maxTilt = ToolboxHumanBalanceController.maxTiltDegrees;
    final vector = Offset(tiltX / maxTilt, tiltY / maxTilt);
    final strength = vector.distance.clamp(0, 1).toDouble();
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.16 + strength * 0.28);
    if (strength < 0.05) {
      canvas.drawLine(
        center + Offset(-halfWidth * 0.10, 0),
        center + Offset(halfWidth * 0.10, 0),
        linePaint,
      );
      canvas.drawLine(
        center + Offset(0, -halfHeight * 0.12),
        center + Offset(0, halfHeight * 0.12),
        linePaint,
      );
      return;
    }
    final end =
        center +
        Offset(vector.dx * halfWidth * 0.42, vector.dy * halfHeight * 0.46);
    canvas.drawLine(center, end, linePaint);
    final direction = end - center;
    final angle = math.atan2(direction.dy, direction.dx);
    final arrowSize = 7.0 + strength * 4.0;
    final arrowPath = Path()
      ..moveTo(end.dx, end.dy)
      ..lineTo(
        end.dx - math.cos(angle - 0.55) * arrowSize,
        end.dy - math.sin(angle - 0.55) * arrowSize,
      )
      ..moveTo(end.dx, end.dy)
      ..lineTo(
        end.dx - math.cos(angle + 0.55) * arrowSize,
        end.dy - math.sin(angle + 0.55) * arrowSize,
      );
    canvas.drawPath(arrowPath, linePaint);
    canvas.drawCircle(
      end,
      3.5 + strength * 3.5,
      Paint()..color = accent.withValues(alpha: 0.36 + strength * 0.22),
    );
  }

  Offset _projectOnPlatform({
    required double x,
    required double y,
    required Offset topLeft,
    required Offset topRight,
    required Offset bottomRight,
    required Offset bottomLeft,
  }) {
    final tx = ((x + 1) / 2).clamp(-0.12, 1.12).toDouble();
    final ty = ((y + 1) / 2).clamp(-0.12, 1.12).toDouble();
    final top = _lerp(topLeft, topRight, tx);
    final bottom = _lerp(bottomLeft, bottomRight, tx);
    return _lerp(top, bottom, ty);
  }

  Offset _lerp(Offset a, Offset b, double t) {
    return Offset(a.dx + (b.dx - a.dx) * t, a.dy + (b.dy - a.dy) * t);
  }

  @override
  bool shouldRepaint(covariant _BalanceStagePainter oldDelegate) {
    return oldDelegate.state != state ||
        oldDelegate.tiltX != tiltX ||
        oldDelegate.tiltY != tiltY ||
        oldDelegate.origin != origin ||
        oldDelegate.radius != radius ||
        oldDelegate.accent != accent;
  }
}

String _formatPercent(num value) => '${value.clamp(0, 999).round()}%';

String _formatDegrees(num value) => '${value.round()}°';

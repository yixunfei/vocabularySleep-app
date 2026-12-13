part of 'toolbox_human_tests.dart';

class _TracePathProjection {
  const _TracePathProjection({
    required this.distanceAlong,
    required this.distanceToPath,
  });

  final double distanceAlong;
  final double distanceToPath;
}

class _TraceTrackPainter extends CustomPainter {
  const _TraceTrackPainter({
    required this.path,
    required this.activeIndex,
    required this.segmentProgress,
    required this.drawnPoints,
    required this.accent,
    required this.style,
    required this.segmentMode,
    required this.colorSegments,
  });

  final List<Offset> path;
  final int activeIndex;
  final double segmentProgress;
  final List<Offset> drawnPoints;
  final Color accent;
  final _BrainSplitTraceLineStyle style;
  final _BrainSplitTraceSegmentMode segmentMode;
  final bool colorSegments;

  @override
  void paint(Canvas canvas, Size size) {
    if (path.isEmpty) {
      return;
    }
    final strokeWidth = switch (style) {
      _BrainSplitTraceLineStyle.ribbon => 9.0,
      _BrainSplitTraceLineStyle.dotted => 4.5,
      _ => 5.0,
    };
    final activeStrokeWidth = switch (style) {
      _BrainSplitTraceLineStyle.ribbon => 11.0,
      _BrainSplitTraceLineStyle.dotted => 6.0,
      _ => 6.0,
    };
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = accent.withValues(alpha: 0.22);
    final activePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = activeStrokeWidth
      ..strokeCap = StrokeCap.round
      ..color = accent.withValues(alpha: 0.78);
    final nodePaint = Paint()..style = PaintingStyle.fill;
    final pathPoints = path
        .map((point) => Offset(point.dx * size.width, point.dy * size.height))
        .toList(growable: false);
    _drawStyledPath(canvas, pathPoints, paint, style);
    if (drawnPoints.length > 1) {
      final drawnPath = drawnPoints
          .map((point) => Offset(point.dx * size.width, point.dy * size.height))
          .toList(growable: false);
      final drawnPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = activeStrokeWidth + 1
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = BimanualCoordinationTestPage._dangerAccent.withValues(
          alpha: 0.64,
        );
      _drawStyledPath(
        canvas,
        drawnPath,
        drawnPaint,
        _BrainSplitTraceLineStyle.solid,
      );
    }
    if (colorSegments) {
      for (var index = 0; index < pathPoints.length - 1; index += 1) {
        final segmentPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth + 1
          ..strokeCap = StrokeCap.round
          ..color = _segmentColor(
            index,
          ).withValues(alpha: index < activeIndex ? 0.58 : 0.24);
        _drawStyledPath(
          canvas,
          <Offset>[pathPoints[index], pathPoints[index + 1]],
          segmentPaint,
          style,
        );
      }
    }
    if (activeIndex > 1) {
      _drawStyledPath(
        canvas,
        pathPoints.take(math.min(activeIndex, pathPoints.length)).toList(),
        activePaint,
        style,
      );
    }
    if (activeIndex < pathPoints.length) {
      final start = pathPoints[activeIndex - 1];
      final end = pathPoints[activeIndex];
      final livePoint = start + (end - start) * segmentProgress;
      final livePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = activeStrokeWidth + 2
        ..strokeCap = StrokeCap.round
        ..color = BimanualCoordinationTestPage._dangerAccent.withValues(
          alpha: 0.78,
        );
      _drawStyledPath(
        canvas,
        <Offset>[start, livePoint],
        livePaint,
        _BrainSplitTraceLineStyle.solid,
      );
    }
    if (activeIndex < pathPoints.length) {
      _drawDirectionHint(
        canvas,
        pathPoints[activeIndex - 1],
        pathPoints[activeIndex],
        size,
      );
    }
    for (var index = 0; index < pathPoints.length; index += 1) {
      final point = pathPoints[index];
      final isNext = index == activeIndex;
      nodePaint.color = index < activeIndex
          ? accent
          : isNext
          ? BimanualCoordinationTestPage._dangerAccent
          : accent.withValues(alpha: 0.34);
      canvas.drawCircle(point, isNext ? 12 : 7, nodePaint);
      if (isNext) {
        final ring = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = BimanualCoordinationTestPage._dangerAccent.withValues(
            alpha: 0.70,
          );
        canvas.drawCircle(point, 18, ring);
      }
    }
  }

  void _drawStyledPath(
    Canvas canvas,
    List<Offset> points,
    Paint paint,
    _BrainSplitTraceLineStyle style,
  ) {
    if (points.length < 2) {
      return;
    }
    if (style == _BrainSplitTraceLineStyle.solid ||
        style == _BrainSplitTraceLineStyle.ribbon) {
      final linePath = Path()..moveTo(points.first.dx, points.first.dy);
      for (var index = 1; index < points.length; index += 1) {
        final point = points[index];
        if (_useCurve(index)) {
          final previous = points[index - 1];
          final mid = Offset(
            (previous.dx + point.dx) / 2,
            (previous.dy + point.dy) / 2,
          );
          final normal = Offset(point.dy - previous.dy, previous.dx - point.dx);
          final distance = (point - previous).distance;
          final control = distance <= 0
              ? mid
              : mid + normal / distance * math.min(28.0, distance * 0.22);
          linePath.quadraticBezierTo(
            control.dx,
            control.dy,
            point.dx,
            point.dy,
          );
        } else {
          linePath.lineTo(point.dx, point.dy);
        }
      }
      canvas.drawPath(linePath, paint);
      if (style == _BrainSplitTraceLineStyle.ribbon) {
        final highlight = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(2, paint.strokeWidth * 0.28)
          ..strokeCap = StrokeCap.round
          ..color = Colors.white.withValues(alpha: 0.34);
        canvas.drawPath(linePath, highlight);
      }
      return;
    }
    for (var index = 0; index < points.length - 1; index += 1) {
      final start = points[index];
      final end = points[index + 1];
      final vector = end - start;
      final distance = vector.distance;
      if (distance <= 0) {
        continue;
      }
      final direction = vector / distance;
      final dash = style == _BrainSplitTraceLineStyle.dotted ? 2.0 : 14.0;
      final gap = style == _BrainSplitTraceLineStyle.dotted ? 10.0 : 8.0;
      for (var offset = 0.0; offset < distance; offset += dash + gap) {
        final from = start + direction * offset;
        final to = start + direction * math.min(distance, offset + dash);
        if (style == _BrainSplitTraceLineStyle.dotted) {
          canvas.drawCircle(from, paint.strokeWidth * 0.64, paint);
        } else {
          canvas.drawLine(from, to, paint);
        }
      }
    }
  }

  bool _useCurve(int index) {
    return switch (segmentMode) {
      _BrainSplitTraceSegmentMode.straight => false,
      _BrainSplitTraceSegmentMode.curved => true,
      _BrainSplitTraceSegmentMode.random => index.isEven,
    };
  }

  Color _segmentColor(int index) {
    const colors = <Color>[
      Color(0xFF73A7C4),
      Color(0xFFD08A3A),
      Color(0xFFB96D5A),
      Color(0xFF7DAA72),
      Color(0xFF8C79B8),
    ];
    return colors[index % colors.length];
  }

  void _drawDirectionHint(Canvas canvas, Offset start, Offset end, Size size) {
    final vector = end - start;
    final distance = vector.distance;
    if (distance <= 0) {
      return;
    }
    final direction = vector / distance;
    final center = start + direction * math.min(distance * 0.58, distance - 4);
    final normal = Offset(-direction.dy, direction.dx);
    final arrowSize = math.min(size.shortestSide * 0.045, 18.0);
    final path = Path()
      ..moveTo(
        center.dx + direction.dx * arrowSize,
        center.dy + direction.dy * arrowSize,
      )
      ..lineTo(
        center.dx -
            direction.dx * arrowSize * 0.72 +
            normal.dx * arrowSize * 0.46,
        center.dy -
            direction.dy * arrowSize * 0.72 +
            normal.dy * arrowSize * 0.46,
      )
      ..lineTo(
        center.dx -
            direction.dx * arrowSize * 0.72 -
            normal.dx * arrowSize * 0.46,
        center.dy -
            direction.dy * arrowSize * 0.72 -
            normal.dy * arrowSize * 0.46,
      )
      ..close();
    final arrowPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = BimanualCoordinationTestPage._dangerAccent.withValues(
        alpha: 0.82,
      );
    canvas.drawPath(path, arrowPaint);
  }

  @override
  bool shouldRepaint(covariant _TraceTrackPainter oldDelegate) {
    return oldDelegate.path != path ||
        oldDelegate.activeIndex != activeIndex ||
        oldDelegate.segmentProgress != segmentProgress ||
        oldDelegate.drawnPoints != drawnPoints ||
        oldDelegate.accent != accent ||
        oldDelegate.style != style ||
        oldDelegate.segmentMode != segmentMode ||
        oldDelegate.colorSegments != colorSegments;
  }
}

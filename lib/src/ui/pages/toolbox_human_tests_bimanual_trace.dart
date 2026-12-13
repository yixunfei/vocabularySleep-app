part of 'toolbox_human_tests.dart';

class _BrainSplitTraceLane extends StatefulWidget {
  const _BrainSplitTraceLane({
    required this.spec,
    required this.running,
    required this.onCompleted,
    required this.progress,
    this.denseFullscreen = false,
  });

  final _BrainSplitTaskSpec spec;
  final bool running;
  final ValueChanged<_BrainSplitLaneResult> onCompleted;
  final _BrainSplitLaneProgress progress;
  final bool denseFullscreen;

  @override
  State<_BrainSplitTraceLane> createState() => _BrainSplitTraceLaneState();
}

class _TraceProgress {
  List<Offset> path = <Offset>[];
  List<Offset> drawnPoints = <Offset>[];
  List<double> pathDistances = <double>[];
  int nextIndex = 1;
  double segmentProgress = 0;
  double traceProgressDistance = 0;
  double traceTotalDistance = 0;
  double drawnDistance = 0;
  int traceSampleCount = 0;
  bool completed = false;
  int mistakes = 0;
}

class _BrainSplitTraceLaneState extends State<_BrainSplitTraceLane> {
  late final _TraceProgress _data;
  Offset? _pointer;
  Offset? _lastPointer;
  bool _started = false;
  bool _offPath = false;

  @override
  void initState() {
    super.initState();
    final saved = widget.progress.trace;
    _data = saved ?? _TraceProgress();
    if (saved != null) return;
    widget.progress.trace = _data;
    _data.path = _buildPath(
      widget.spec.seed,
      widget.spec.tracePattern,
      widget.spec.traceNodeCount,
    );
    _data.pathDistances = _buildPathDistances(_data.path);
    _data.traceTotalDistance = _data.pathDistances.isEmpty
        ? 0
        : _data.pathDistances.last;
  }

  @override
  void didUpdateWidget(covariant _BrainSplitTraceLane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.running) {
      _pointer = null;
      _lastPointer = null;
      _started = false;
    }
  }

  List<Offset> _buildPath(
    int seed,
    _BrainSplitTracePattern pattern,
    int requestedCount,
  ) {
    final count = requestedCount.clamp(4, 12).toInt();
    final fixedGeometry = _buildFixedGeometryPath(pattern, count);
    if (fixedGeometry.isNotEmpty) {
      return fixedGeometry;
    }
    final random = math.Random(seed * 1009 + pattern.index * 97 + count * 13);
    if (widget.spec.traceSegmentMode == _BrainSplitTraceSegmentMode.random ||
        widget.spec.traceMinAngleDegrees > 15) {
      final constrained = _buildDirectedPath(seed, pattern, count, random);
      if (constrained.isNotEmpty) {
        return constrained;
      }
    }
    switch (pattern) {
      case _BrainSplitTracePattern.mixed:
        return _buildPath(
          seed,
          _BrainSplitTracePattern.values[1 +
              seed % (_BrainSplitTracePattern.values.length - 1)],
          count,
        );
      case _BrainSplitTracePattern.zigzag:
        return List<Offset>.generate(count, (index) {
          final t = count == 1 ? 0.0 : index / (count - 1);
          final jitterX = (random.nextDouble() - 0.5) * 0.045;
          final high = 0.29 + random.nextDouble() * 0.08;
          final low = 0.71 - random.nextDouble() * 0.08;
          final y = index.isEven ? low : high;
          return _traceNode(0.12 + t * 0.76 + jitterX, y);
        });
      case _BrainSplitTracePattern.wave:
        return List<Offset>.generate(count, (index) {
          final t = count == 1 ? 0.0 : index / (count - 1);
          final phase = random.nextDouble() * math.pi * 0.8;
          final amplitude = 0.17 + random.nextDouble() * 0.07;
          final wave = math.sin(
            (t * (1.7 + random.nextDouble() * 0.8)) * math.pi + phase,
          );
          return _traceNode(
            0.10 + t * 0.80,
            0.50 + wave * amplitude + (random.nextDouble() - 0.5) * 0.035,
          );
        });
      case _BrainSplitTracePattern.star:
        final center = const Offset(0.5, 0.5);
        final phase = -math.pi / 2 + random.nextDouble() * math.pi * 0.18;
        return List<Offset>.generate(count, (index) {
          final angle =
              phase + index * math.pi * (1.42 + random.nextDouble() * 0.22);
          final radius =
              (index.isEven ? 0.38 : 0.18) + (random.nextDouble() - 0.5) * 0.07;
          return _traceNode(
            center.dx + math.cos(angle) * radius,
            center.dy + math.sin(angle) * radius,
          );
        });
      case _BrainSplitTracePattern.spiral:
        final phase = random.nextDouble() * math.pi;
        return List<Offset>.generate(count, (index) {
          final t = count == 1 ? 0.0 : index / (count - 1);
          final angle =
              phase + t * math.pi * (2.05 + random.nextDouble() * 0.85);
          final radius = 0.10 + t * (0.34 + random.nextDouble() * 0.05);
          return _traceNode(
            0.5 + math.cos(angle) * radius,
            0.52 + math.sin(angle) * radius,
          );
        });
      case _BrainSplitTracePattern.box:
        final left = 0.10 + random.nextDouble() * 0.06;
        final right = 0.82 + random.nextDouble() * 0.08;
        final top = 0.14 + random.nextDouble() * 0.06;
        final bottom = 0.76 + random.nextDouble() * 0.10;
        final midX = 0.38 + random.nextDouble() * 0.24;
        final midY = 0.42 + random.nextDouble() * 0.18;
        final anchors = <Offset>[
          _traceNode(left, top),
          _traceNode(right, top),
          _traceNode(right, bottom),
          _traceNode(left, bottom),
          _traceNode(left, midY),
          _traceNode(midX, midY),
          _traceNode(midX, top + (bottom - top) * 0.68),
          _traceNode(right - 0.14, top + (bottom - top) * 0.68),
          _traceNode(right - 0.14, top + (bottom - top) * 0.44),
          _traceNode(left + 0.22, top + (bottom - top) * 0.44),
        ];
        return anchors.take(count).toList(growable: false);
      case _BrainSplitTracePattern.steps:
        return List<Offset>.generate(count, (index) {
          final t = count == 1 ? 0.0 : index / (count - 1);
          final stair = index / math.max(1, count - 1);
          final x =
              0.14 +
              (index.isEven
                  ? t * 0.72
                  : (t - 0.06 - random.nextDouble() * 0.06) * 0.72);
          return _traceNode(
            x,
            0.78 - stair * (0.50 + random.nextDouble() * 0.08),
          );
        });
      case _BrainSplitTracePattern.loop:
        final phase = random.nextDouble() * math.pi;
        final verticalPhase = seed.isEven ? 0.0 : math.pi / 2;
        return List<Offset>.generate(count, (index) {
          final t = count == 1 ? 0.0 : index / (count - 1);
          final angle = t * math.pi * 2;
          final x =
              0.5 +
              math.sin(angle + phase) * (0.26 + random.nextDouble() * 0.06);
          final y =
              0.5 +
              math.sin(angle * 2 + verticalPhase + phase * 0.3) *
                  (0.18 + random.nextDouble() * 0.05);
          return _traceNode(x, y);
        });
      case _BrainSplitTracePattern.triangle:
      case _BrainSplitTracePattern.square:
      case _BrainSplitTracePattern.rectangle:
      case _BrainSplitTracePattern.circle:
      case _BrainSplitTracePattern.trapezoid:
      case _BrainSplitTracePattern.diamond:
      case _BrainSplitTracePattern.polyhedron:
        return _buildFixedGeometryPath(pattern, count);
    }
  }

  List<Offset> _buildFixedGeometryPath(
    _BrainSplitTracePattern pattern,
    int requestedCount,
  ) {
    switch (pattern) {
      case _BrainSplitTracePattern.triangle:
        return <Offset>[
          const Offset(0.50, 0.12),
          const Offset(0.86, 0.82),
          const Offset(0.14, 0.82),
          const Offset(0.50, 0.12),
        ];
      case _BrainSplitTracePattern.square:
        return <Offset>[
          const Offset(0.18, 0.18),
          const Offset(0.82, 0.18),
          const Offset(0.82, 0.82),
          const Offset(0.18, 0.82),
          const Offset(0.18, 0.18),
        ];
      case _BrainSplitTracePattern.rectangle:
        return <Offset>[
          const Offset(0.12, 0.25),
          const Offset(0.88, 0.25),
          const Offset(0.88, 0.75),
          const Offset(0.12, 0.75),
          const Offset(0.12, 0.25),
        ];
      case _BrainSplitTracePattern.circle:
        final count = requestedCount.clamp(8, 12).toInt();
        return List<Offset>.generate(count + 1, (index) {
          final angle = -math.pi / 2 + index / count * math.pi * 2;
          return Offset(
            0.5 + math.cos(angle) * 0.34,
            0.5 + math.sin(angle) * 0.34,
          );
        });
      case _BrainSplitTracePattern.trapezoid:
        return <Offset>[
          const Offset(0.32, 0.18),
          const Offset(0.68, 0.18),
          const Offset(0.88, 0.80),
          const Offset(0.12, 0.80),
          const Offset(0.32, 0.18),
        ];
      case _BrainSplitTracePattern.diamond:
        return <Offset>[
          const Offset(0.50, 0.10),
          const Offset(0.88, 0.50),
          const Offset(0.50, 0.90),
          const Offset(0.12, 0.50),
          const Offset(0.50, 0.10),
        ];
      case _BrainSplitTracePattern.polyhedron:
        return <Offset>[
          const Offset(0.50, 0.10),
          const Offset(0.84, 0.30),
          const Offset(0.78, 0.72),
          const Offset(0.50, 0.90),
          const Offset(0.22, 0.72),
          const Offset(0.16, 0.30),
          const Offset(0.50, 0.10),
          const Offset(0.78, 0.72),
          const Offset(0.16, 0.30),
          const Offset(0.84, 0.30),
          const Offset(0.22, 0.72),
        ];
      case _:
        return const <Offset>[];
    }
  }

  Offset _traceNode(double x, double y) {
    return Offset(
      x.clamp(0.10, 0.90).toDouble(),
      y.clamp(0.14, 0.86).toDouble(),
    );
  }

  List<Offset> _buildDirectedPath(
    int seed,
    _BrainSplitTracePattern pattern,
    int count,
    math.Random random,
  ) {
    final startAngle = switch (pattern) {
      _BrainSplitTracePattern.zigzag => seed.isEven ? 0.0 : math.pi,
      _BrainSplitTracePattern.wave => math.pi * 0.08,
      _BrainSplitTracePattern.star => -math.pi / 2,
      _BrainSplitTracePattern.spiral => seed * 0.37,
      _BrainSplitTracePattern.box => seed.isEven ? 0.0 : math.pi / 2,
      _BrainSplitTracePattern.steps => -math.pi / 5,
      _BrainSplitTracePattern.loop => seed * 0.22,
      _BrainSplitTracePattern.mixed => seed * 0.19,
      _BrainSplitTracePattern.triangle => -math.pi / 2,
      _BrainSplitTracePattern.square => 0.0,
      _BrainSplitTracePattern.rectangle => 0.0,
      _BrainSplitTracePattern.circle => -math.pi / 2,
      _BrainSplitTracePattern.trapezoid => 0.0,
      _BrainSplitTracePattern.diamond => -math.pi / 2,
      _BrainSplitTracePattern.polyhedron => -math.pi / 2,
    };
    final minAngle =
        widget.spec.traceMinAngleDegrees.clamp(15.0, 80.0) * math.pi / 180;
    final points = <Offset>[_traceNode(0.5, 0.52)];
    var previousAngle = startAngle;
    for (var index = 1; index < count; index += 1) {
      Offset? accepted;
      for (var attempt = 0; attempt < 24; attempt += 1) {
        final directionJitter = switch (pattern) {
          _BrainSplitTracePattern.zigzag =>
            (index.isEven ? 1 : -1) * (math.pi * 0.55),
          _BrainSplitTracePattern.wave =>
            math.sin(index * 0.9 + seed) * math.pi * 0.36,
          _BrainSplitTracePattern.star => math.pi * 1.42,
          _BrainSplitTracePattern.spiral => math.pi * 0.42 + index * 0.12,
          _BrainSplitTracePattern.box => math.pi / 2,
          _BrainSplitTracePattern.steps => index.isEven ? 0.0 : -math.pi / 2,
          _BrainSplitTracePattern.loop => math.pi * 0.72,
          _BrainSplitTracePattern.mixed =>
            (random.nextDouble() - 0.5) * math.pi * 1.6,
          _BrainSplitTracePattern.triangle => math.pi * 2 / 3,
          _BrainSplitTracePattern.square => math.pi / 2,
          _BrainSplitTracePattern.rectangle => math.pi / 2,
          _BrainSplitTracePattern.circle => math.pi / 5,
          _BrainSplitTracePattern.trapezoid => math.pi / 2,
          _BrainSplitTracePattern.diamond => math.pi / 2,
          _BrainSplitTracePattern.polyhedron => math.pi / 3,
        };
        final angle =
            previousAngle +
            directionJitter.toDouble() +
            (random.nextDouble() - 0.5) * math.pi * 0.46;
        final delta = _angleDelta(angle, previousAngle).abs();
        if (index > 1 && delta < minAngle && attempt < 18) {
          continue;
        }
        final length = 0.16 + random.nextDouble() * 0.22;
        final current = points.last;
        final candidate = _traceNode(
          current.dx + math.cos(angle) * length,
          current.dy + math.sin(angle) * length,
        );
        if ((candidate - current).distance < 0.12 && attempt < 20) {
          continue;
        }
        accepted = candidate;
        previousAngle = angle;
        break;
      }
      if (accepted == null) {
        final fallbackAngle = previousAngle + minAngle;
        final current = points.last;
        accepted = _traceNode(
          current.dx + math.cos(fallbackAngle) * 0.18,
          current.dy + math.sin(fallbackAngle) * 0.18,
        );
        previousAngle = fallbackAngle;
      }
      points.add(accepted);
    }
    return points;
  }

  double _angleDelta(double a, double b) {
    var delta = (a - b) % (math.pi * 2);
    if (delta > math.pi) {
      delta -= math.pi * 2;
    }
    if (delta < -math.pi) {
      delta += math.pi * 2;
    }
    return delta;
  }

  List<double> _buildPathDistances(List<Offset> path) {
    if (path.isEmpty) {
      return const <double>[];
    }
    final distances = <double>[0];
    for (var index = 1; index < path.length; index += 1) {
      distances.add(distances.last + (path[index] - path[index - 1]).distance);
    }
    return distances;
  }

  void _beginPointer(Offset localPosition, Size size) {
    if (!widget.running || _data.completed || _data.path.length < 2) return;
    final normalized = _normalizePointer(localPosition, size);
    final anchor = Offset.lerp(
      _data.path[_data.nextIndex - 1],
      _data.path[_data.nextIndex],
      _data.segmentProgress,
    )!;
    setState(() {
      _started =
          (normalized - anchor).distance <= widget.spec.traceThreshold * 1.15;
      _offPath = !_started;
      _pointer = localPosition;
      _lastPointer = localPosition;
      if (_started) {
        _data.drawnPoints = <Offset>[normalized];
      }
    });
  }

  void _handleMove(Offset localPosition, Size size) {
    if (!mounted ||
        !widget.running ||
        _data.completed ||
        _data.path.length < 2) {
      return;
    }
    if (!_started) {
      _beginPointer(localPosition, size);
      return;
    }

    final threshold = widget.spec.traceThreshold;
    final previousPointer = _lastPointer ?? localPosition;
    final pointerMove =
        (_normalizePointer(localPosition, size) -
                _normalizePointer(previousPointer, size))
            .distance;
    if (_data.traceTotalDistance <= 0) {
      return;
    }
    final currentDistance = _data.traceProgressDistance;
    final normalizedPosition = _normalizePointer(localPosition, size);
    final segmentStartDistance = _data.pathDistances[_data.nextIndex - 1];
    final segmentEndDistance = _data.pathDistances[_data.nextIndex];
    final projection = _projectOntoPath(
      normalizedPosition,
      segmentIndex: _data.nextIndex - 1,
    );
    if (projection == null) {
      setState(() {
        _pointer = localPosition;
        _lastPointer = localPosition;
        _data.mistakes += 1;
      });
      return;
    }
    final distanceToPath = projection.distanceToPath;
    final projectedDistance = projection.distanceAlong;
    final forwardDistance = projectedDistance - currentDistance;
    final target = _data.path[_data.nextIndex];
    final snap = math.min(
      threshold * 0.64,
      (segmentEndDistance - segmentStartDistance) * .26,
    );
    final nearTarget = (normalizedPosition - target).distance <= snap;
    final accepted =
        (distanceToPath <= threshold || nearTarget) &&
        forwardDistance >= -threshold * 0.42 &&
        projectedDistance >= segmentStartDistance - threshold * 0.65 &&
        projectedDistance <= segmentEndDistance + threshold * 0.25 &&
        pointerMove < 0.28 &&
        forwardDistance <= math.max(0.12, pointerMove + threshold);
    if (!accepted) {
      setState(() {
        _pointer = localPosition;
        _lastPointer = localPosition;
        if (!_offPath && distanceToPath > threshold * 1.38) {
          _data.mistakes += 1;
          _offPath = true;
        }
      });
      return;
    }

    final nearSegmentEnd =
        nearTarget || projectedDistance >= segmentEndDistance - snap * .5;
    final nextDistance = math.max(
      currentDistance,
      nearSegmentEnd ? segmentEndDistance : projectedDistance,
    );
    final progressDelta = nextDistance - currentDistance;
    final shouldCountSample =
        progressDelta > 0.006 || pointerMove > threshold * 0.18;
    setState(() {
      _pointer = localPosition;
      _lastPointer = localPosition;
      _offPath = false;
      _data.traceProgressDistance = nextDistance;
      _data.drawnDistance += pointerMove;
      if (shouldCountSample) {
        _data.traceSampleCount += 1;
      }
      _data.drawnPoints = <Offset>[..._data.drawnPoints, normalizedPosition];
      if (_data.drawnPoints.length > 160) {
        _data.drawnPoints = _data.drawnPoints.sublist(
          _data.drawnPoints.length - 160,
        );
      }
      _syncProgressFromDistance();
      _settleReachedSegments();
    });
    _checkCompletion();
  }

  void _endPointer() {
    if (!mounted || _data.completed) {
      return;
    }
    setState(() {
      _started = false;
      _lastPointer = null;
      _pointer = null;
    });
  }

  Offset _normalizePointer(Offset localPosition, Size size) {
    return Offset(
      (localPosition.dx / math.max(1, size.width)).clamp(0.0, 1.0).toDouble(),
      (localPosition.dy / math.max(1, size.height)).clamp(0.0, 1.0).toDouble(),
    );
  }

  _TracePathProjection? _projectOntoPath(
    Offset point, {
    required int segmentIndex,
  }) {
    if (_data.path.length < 2 ||
        _data.pathDistances.length != _data.path.length) {
      return null;
    }
    final index = segmentIndex.clamp(0, _data.path.length - 2).toInt();
    final segmentStartDistance = _data.pathDistances[index];
    final segmentEndDistance = _data.pathDistances[index + 1];
    final start = _data.path[index];
    final end = _data.path[index + 1];
    final vector = end - start;
    final lengthSquared = vector.dx * vector.dx + vector.dy * vector.dy;
    if (lengthSquared <= 0) {
      return null;
    }
    final pointerVector = point - start;
    final projection =
        (pointerVector.dx * vector.dx + pointerVector.dy * vector.dy) /
        lengthSquared;
    final clampedProjection = projection.clamp(0.0, 1.0).toDouble();
    final closest = start + vector * clampedProjection;
    return _TracePathProjection(
      distanceAlong:
          segmentStartDistance +
          (segmentEndDistance - segmentStartDistance) * clampedProjection,
      distanceToPath: (point - closest).distance,
    );
  }

  void _syncProgressFromDistance() {
    if (_data.pathDistances.length < 2) {
      _data.nextIndex = 1;
      _data.segmentProgress = 0;
      return;
    }
    final progress = _data.traceProgressDistance.clamp(
      0.0,
      _data.traceTotalDistance,
    );
    var nextIndex = 1;
    while (nextIndex < _data.pathDistances.length - 1 &&
        progress >= _data.pathDistances[nextIndex] - 0.0008) {
      nextIndex += 1;
    }
    final segmentStart = _data.pathDistances[nextIndex - 1];
    final segmentEnd = _data.pathDistances[nextIndex];
    _data.nextIndex = nextIndex;
    _data.segmentProgress = segmentEnd <= segmentStart
        ? 0
        : ((progress - segmentStart) / (segmentEnd - segmentStart))
              .clamp(0.0, 1.0)
              .toDouble();
  }

  void _settleReachedSegments() {
    while (_data.nextIndex < _data.pathDistances.length - 1 &&
        _data.traceProgressDistance >=
            _data.pathDistances[_data.nextIndex] - 0.003) {
      _data.nextIndex += 1;
    }
    if (_data.nextIndex >= _data.pathDistances.length - 1 &&
        _data.traceProgressDistance >= _data.traceTotalDistance - 0.004) {
      _data.nextIndex = _data.path.length;
      _data.segmentProgress = 1;
    } else {
      _syncProgressFromDistance();
    }
  }

  void _checkCompletion() {
    if (_data.completed || _data.traceTotalDistance <= 0) {
      return;
    }
    final minDrawnRatio = switch (widget.spec.difficulty) {
      _BimanualDifficulty.relaxed => 0.38,
      _BimanualDifficulty.standard => 0.42,
      _BimanualDifficulty.hard => 0.48,
      _BimanualDifficulty.expert => 0.52,
    };
    final minSamples = math.max(6, (_data.path.length - 1) * 2);
    final reachedEnd =
        _data.nextIndex >= _data.path.length &&
        _data.traceProgressDistance >= _data.traceTotalDistance * 0.992;
    if (!reachedEnd) {
      return;
    }
    final tracedEnough =
        _data.drawnDistance >= _data.traceTotalDistance * minDrawnRatio &&
        _data.traceSampleCount >= minSamples;
    if (!tracedEnough) {
      setState(() {
        _data.mistakes += 1;
        _started = false;
        _data.traceProgressDistance = 0;
        _data.drawnDistance = 0;
        _data.drawnPoints = [];
        _data.traceSampleCount = 0;
        _syncProgressFromDistance();
      });
      return;
    }
    _complete(true);
  }

  void _complete(bool success) {
    if (_data.completed) {
      return;
    }
    _data.completed = true;
    final elapsed = math.max(1, widget.progress.clock.elapsedMilliseconds);
    final scoreDelta = success
        ? math.max(1, 14 + (_data.path.length - 1) * 2 - _data.mistakes * 2)
        : -6;
    widget.onCompleted(
      _BrainSplitLaneResult(
        success: success,
        milliseconds: elapsed,
        scoreDelta: scoreDelta,
        detail: widget.spec.goalText,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalSegments = math.max(1, _data.path.length - 1);
    final completedSegments = _data.completed
        ? totalSegments
        : (_data.nextIndex - 1).clamp(0, totalSegments).toInt();
    final progressText = '$completedSegments/$totalSegments';
    final progressValue = _data.traceTotalDistance <= 0
        ? 0.0
        : (_data.traceProgressDistance / _data.traceTotalDistance).clamp(
            0.0,
            1.0,
          );
    return _BrainSplitLaneFrame(
      accent: widget.spec.accent,
      title: widget.spec.title,
      subtitle: widget.spec.subtitle,
      completed: _data.completed,
      progressText: progressText,
      progressValue: progressValue,
      statusText: _data.completed
          ? AppI18n(
              Localizations.localeOf(context).languageCode,
            ).t('toolbox.sleep.rhythm.completed')
          : AppI18n(Localizations.localeOf(context).languageCode).t(
              'inline.ui.pages.toolbox_human_tests_bimanual.trace_along_the_line_5a3aa7',
            ),

      denseFullscreen: widget.denseFullscreen,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          if (size.isEmpty) {
            return const SizedBox.shrink();
          }
          return _LaneTouchSurface(
            enabled: widget.running && !_data.completed,
            onDown: (point) => _beginPointer(point, size),
            onMove: (point) => _handleMove(point, size),
            onUp: _endPointer,
            onCancel: _endPointer,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                AnimatedOpacity(
                  opacity: _data.completed ? 0.72 : 1,
                  duration: const Duration(milliseconds: 180),
                  child: CustomPaint(
                    painter: _TraceTrackPainter(
                      path: _data.path,
                      activeIndex: _data.nextIndex,
                      segmentProgress: _data.segmentProgress,
                      drawnPoints: _data.drawnPoints,
                      accent: widget.spec.accent,
                      style: widget.spec.traceLineStyle,
                      segmentMode: widget.spec.traceSegmentMode,
                      colorSegments: widget.spec.traceColorSegments,
                    ),
                  ),
                ),
                if (_pointer != null)
                  Positioned(
                    left: _pointer!.dx - 8,
                    top: _pointer!.dy - 8,
                    child: Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: widget.spec.accent.withValues(alpha: 0.9),
                        shape: BoxShape.circle,
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: widget.spec.accent.withValues(alpha: 0.22),
                            blurRadius: 10,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

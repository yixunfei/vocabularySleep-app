part of 'toolbox_human_tests.dart';

enum _DragTrackDifficulty { gentle, standard, expert }

enum _DragRoute { random, wave, zigzag }

class _DragCourse {
  _DragCourse(this.points) : lengths = List<double>.filled(points.length, 0) {
    for (var i = 1; i < points.length; i++) {
      lengths[i] = lengths[i - 1] + (points[i] - points[i - 1]).distance;
    }
  }

  // Progress is a fractional vertex index, so rotating preserves the exact
  // checkpoint even when horizontal and vertical distances scale differently.
  final List<Offset> points;
  final List<double> lengths;

  Offset at(double index) {
    final i = index.floor();
    if (i >= points.length - 1) return points.last;
    return points[i] + (points[i + 1] - points[i]) * (index - i);
  }

  double arc(double index) {
    final i = index.floor();
    if (i >= points.length - 1) return lengths.last;
    return lengths[i] + (lengths[i + 1] - lengths[i]) * (index - i);
  }

  ({double distance, double index}) project(Offset position) {
    var best = double.infinity;
    var index = 0.0;
    for (var i = 0; i < points.length - 1; i++) {
      final segment = points[i + 1] - points[i];
      if (segment.distanceSquared == 0) continue;
      final delta = position - points[i];
      final t =
          ((delta.dx * segment.dx + delta.dy * segment.dy) /
                  segment.distanceSquared)
              .clamp(0.0, 1.0);
      final error = (delta - segment * t).distanceSquared;
      if (error < best) {
        best = error;
        index = i + t;
      }
    }
    return (distance: math.sqrt(best), index: index);
  }
}

class _DragTrackRecord {
  const _DragTrackRecord({
    required this.milliseconds,
    required this.offTrackEvents,
    required this.interruptions,
    required this.averageDeviation,
    required this.maxDeviation,
  });

  final int milliseconds;
  final int offTrackEvents;
  final int interruptions;
  final double averageDeviation;
  final double maxDeviation;
}

class _DragAttempt extends ChangeNotifier {
  _DragAttempt({
    required _DragRoute route,
    required _DragTrackDifficulty difficulty,
    required this.trackWidth,
    required int round,
    required int seed,
  }) : _path = _generate(route, difficulty, round, seed);

  final double trackWidth;
  final List<Offset> _path;
  final Stopwatch _clock = Stopwatch();

  int? _pointer;
  Size? _gestureSize;
  Size? _size;
  _DragCourse? _course;
  Offset _offset = Offset.zero;
  Offset? _cursor;
  double _checkpoint = 0;
  bool _offTrack = false;
  int _excursions = 0;
  int _interruptions = 0;
  double _deviationSum = 0;
  double _travel = 0;
  double _maxDeviation = 0;

  double get checkpoint => _checkpoint;
  double get progress => _checkpoint / (_path.length - 1);
  Offset? get cursor => _cursor;
  bool get held => _pointer != null;
  bool get offTrack => _offTrack;
  bool get complete => _checkpoint >= _path.length - 1;
  int get excursions => _excursions;
  double get averageDeviation => _travel > 0 ? _deviationSum / _travel : 0;

  _DragTrackRecord get record => _DragTrackRecord(
    milliseconds: math.max(1, _clock.elapsedMilliseconds),
    offTrackEvents: _excursions,
    interruptions: _interruptions,
    averageDeviation: averageDeviation,
    maxDeviation: _maxDeviation,
  );

  static List<Offset> _generate(
    _DragRoute route,
    _DragTrackDifficulty difficulty,
    int round,
    int seed,
  ) {
    final random = math.Random(seed + round);
    final level = difficulty.index;
    final segments = switch (route) {
      _DragRoute.random => 4 + level * 2,
      _DragRoute.wave => 48,
      _DragRoute.zigzag => 3 + level * 2,
    };
    final amplitude = 0.16 + level * 0.085;
    final phase = random.nextDouble() * math.pi * 2;
    final direction = round.isEven ? 1.0 : -1.0;
    return List<Offset>.generate(segments + 1, (i) {
      final t = i / segments;
      if (i == 0 || i == segments) return Offset(t, 0.5);
      final y = switch (route) {
        _DragRoute.random =>
          math.sin(phase + t * math.pi * 2.6) * 0.65 +
              (random.nextDouble() - 0.5),
        _DragRoute.wave => direction * math.sin(t * math.pi * (2 + level)),
        _DragRoute.zigzag => i.isOdd ? -direction : direction,
      };
      return Offset(t, 0.5 + amplitude * y.clamp(-1.0, 1.0));
    }, growable: false);
  }

  _DragCourse course(Size size) {
    if (_size != size) {
      _size = size;
      final insetX = math.min(size.width / 4, 28.0);
      final insetY = math.min(size.height / 4, trackWidth / 2 + 6);
      _course = _DragCourse([
        for (final point in _path)
          Offset(
            insetX + (size.width - 2 * insetX) * point.dx,
            insetY + (size.height - 2 * insetY) * point.dy,
          ),
      ]);
    }
    return _course!;
  }

  bool begin(PointerDownEvent event, Size size) {
    if (held || complete || size.isEmpty) return false;
    final anchor = course(size).at(_checkpoint);
    if ((event.localPosition - anchor).distance > 24) return false;
    _pointer = event.pointer;
    _gestureSize = size;
    _offset = anchor - event.localPosition;
    _cursor = anchor;
    _offTrack = false;
    _clock.start();
    notifyListeners();
    return true;
  }

  bool move(PointerMoveEvent event, Size size) {
    if (_pointer != event.pointer) return false;
    if (_gestureSize != size ||
        !(Offset.zero & size).contains(event.localPosition)) {
      release();
      return false;
    }
    final track = course(size);
    final from = _cursor!;
    final to = event.localPosition + _offset;
    final travel = (to - from).distance;
    if (travel == 0) return false;
    _cursor = to;
    // A single teleport cannot establish continuity. For real swipes, sample
    // the intervening line and weight error by travel rather than event rate.
    if (travel > math.max(80.0, size.width * 0.4)) {
      _leaveTrack();
    } else {
      final steps = (travel / 4).ceil();
      final step = travel / steps;
      for (var i = 1; i <= steps; i++) {
        final point = Offset.lerp(from, to, i / steps)!;
        final projected = track.project(point);
        final deviation = projected.distance;
        _deviationSum += deviation * step;
        _travel += step;
        _maxDeviation = math.max(_maxDeviation, deviation);
        final radius = trackWidth / 2;
        if (_offTrack && (point - track.at(_checkpoint)).distance > radius) {
          continue;
        }
        if (deviation > radius ||
            track.arc(projected.index) - track.arc(_checkpoint) > trackWidth) {
          _leaveTrack();
          continue;
        }
        _offTrack = false;
        _checkpoint = math.max(_checkpoint, projected.index);
        if (track.lengths.last - track.arc(_checkpoint) <= 6 &&
            (point - track.points.last).distance <= radius) {
          _checkpoint = (_path.length - 1).toDouble();
          _clock.stop();
          _pointer = null;
          _cursor = null;
          break;
        }
      }
    }
    notifyListeners();
    return complete;
  }

  void _leaveTrack() {
    if (!_offTrack) _excursions++;
    _offTrack = true;
  }

  void release([PointerEvent? event]) {
    if (!held || (event != null && event.pointer != _pointer)) return;
    _clock.stop();
    _pointer = null;
    _cursor = null;
    _offTrack = false;
    _interruptions++;
    notifyListeners();
  }

  @override
  void dispose() {
    _clock.stop();
    super.dispose();
  }
}

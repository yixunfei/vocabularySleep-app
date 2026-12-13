part of 'toolbox_human_tests.dart';

class _BrainSplitBounceLane extends StatefulWidget {
  const _BrainSplitBounceLane({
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
  State<_BrainSplitBounceLane> createState() => _BrainSplitBounceLaneState();
}

class _BounceProgress {
  List<_BrainSplitBallState> balls = <_BrainSplitBallState>[];
  double paddleX = 0.5;
  int rallies = 0;
  int targetRallies = 5;
  bool completed = false;
  bool missed = false;
}

class _BrainSplitBounceLaneState extends State<_BrainSplitBounceLane> {
  late final _BounceProgress _data;
  Timer? _tickTimer;
  Size _arenaSize = const Size.square(1);
  int _lastTick = 0;

  @override
  void initState() {
    super.initState();
    final saved = widget.progress.bounce;
    _data = saved ?? _BounceProgress();
    if (saved == null) {
      widget.progress.bounce = _data;
      _serve();
    }
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant _BrainSplitBounceLane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.running != widget.running) _syncTicker();
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    super.dispose();
  }

  void _serve() {
    _data.targetRallies = widget.spec.targetCount;
    _data.balls = List<_BrainSplitBallState>.generate(
      widget.spec.ballCount.clamp(1, 3).toInt(),
      (index) {
        final direction = (widget.spec.seed + index).isEven ? -1.0 : 1.0;
        return _BrainSplitBallState(
          x: (0.30 + (widget.spec.seed % 4) * 0.10 + index * 0.12)
              .clamp(0.18, 0.82)
              .toDouble(),
          y: (0.26 + index * 0.055).clamp(0.18, 0.42).toDouble(),
          vx:
              direction *
              (0.16 + ((widget.spec.seed + index) % 3) * 0.032) *
              widget.spec.speedScale,
          vy:
              (0.72 + ((widget.spec.seed + index) % 2) * 0.038) *
              widget.spec.speedScale,
        );
      },
    );
    _data.paddleX = 0.5;
  }

  void _syncTicker() {
    _tickTimer?.cancel();
    if (!widget.running || _data.completed) return;
    _lastTick = widget.progress.clock.elapsedMicroseconds;
    _tickTimer = Timer.periodic(const Duration(milliseconds: 20), (_) {
      if (!mounted || !widget.running || _data.completed) return;
      final now = widget.progress.clock.elapsedMicroseconds;
      var dt = ((now - _lastTick) / 1000000).clamp(0.0, 0.08);
      _lastTick = now;
      while (dt > 0 && !_data.completed) {
        final step = math.min(dt, .018);
        _tick(step);
        dt -= step;
      }
    });
  }

  void _tick(double dt) {
    final w = _arenaSize.width;
    final h = _arenaSize.height;
    final radius = widget.spec.ballRadius * _arenaSize.shortestSide;
    final rx = radius / w;
    final ry = radius / h;
    final paddleWidth = widget.spec.paddleWidth;
    const paddleY = .74;
    final paddleHalf = paddleWidth / 2;
    final paddleCenter = _data.paddleX;
    final paddleLeft = paddleCenter - paddleHalf;
    final paddleRight = paddleCenter + paddleHalf;
    final updatedBalls = <_BrainSplitBallState>[];
    for (final ball in _data.balls) {
      var nextX = ball.x + ball.vx * dt;
      var nextY = ball.y + ball.vy * dt;
      var nextVx = ball.vx;
      var nextVy = ball.vy;
      var boosted = false;

      if (nextX <= rx || nextX >= 1 - rx) {
        nextX = nextX.clamp(rx, 1 - rx);
        nextVx = nextX <= rx ? nextVx.abs() : -nextVx.abs();
      }
      if (nextY <= ry) {
        nextY = ry;
        nextVy = nextVy.abs();
      }

      // Bumpers are physical circles, even on a tall or a wide board.
      for (final obstacle in widget.spec.bounceObstacles) {
        final dx = (nextX - obstacle.center.dx) * w;
        final dy = (nextY - obstacle.center.dy) * h;
        final distance = math.sqrt(dx * dx + dy * dy);
        final contact = radius + obstacle.radius * _arenaSize.shortestSide;
        if (distance <= 0 || distance >= contact) continue;
        final nx = dx / distance;
        final ny = dy / distance;
        final dot = nextVx * w * nx + nextVy * h * ny;
        if (dot < 0) {
          nextVx -= 2 * dot * nx / w;
          nextVy -= 2 * dot * ny / h;
          nextX = (nextX + nx * (contact - distance) / w).clamp(rx, 1 - rx);
          nextY = (nextY + ny * (contact - distance) / h).clamp(ry, 1 - ry);
          boosted = true;
        }
      }

      // Judge once at the top edge. A late drag cannot catch a ball below it.
      if (nextVy > 0 && ball.y + ry <= paddleY && nextY + ry >= paddleY) {
        final crossing =
            (paddleY - ry - ball.y) / math.max(1e-6, nextY - ball.y);
        final at = ball.x + (nextX - ball.x) * crossing;
        if (at >= paddleLeft - rx && at <= paddleRight + rx) {
          nextY = paddleY - ry;
          nextVy = -nextVy.abs();
          final bias = ((at - paddleCenter) / paddleHalf).clamp(-1.0, 1.0);
          nextVx += bias * .12;
          boosted = true;
          _data.rallies += 1;
          HapticFeedback.selectionClick();
          if (_data.rallies >= _data.targetRallies) {
            _complete(true);
            return;
          }
        } else {
          _data.missed = true;
          _complete(false);
          return;
        }
      }
      if (boosted && widget.spec.collisionAcceleration) {
        nextVx *= 1.055;
        nextVy *= 1.055;
      }
      final speed = widget.spec.speedScale;
      nextVx = nextVx.clamp(-.72 * speed, .72 * speed);
      nextVy =
          (nextVy < 0 ? -1 : 1) * nextVy.abs().clamp(.58 * speed, 1.12 * speed);
      final trail = <Offset>[
        Offset(ball.x, ball.y),
        ...ball.trail,
      ].take(widget.spec.ballCount == 1 ? 8 : 5).toList(growable: false);
      updatedBalls.add(
        _BrainSplitBallState(
          x: nextX,
          y: nextY,
          vx: nextVx,
          vy: nextVy,
          trail: trail,
        ),
      );
    }

    setState(() {
      _data.balls = updatedBalls;
    });
  }

  void _setPaddle(double normalizedX) {
    if (!widget.running || _data.completed) {
      return;
    }
    setState(() {
      final edge = widget.spec.paddleWidth / 2;
      _data.paddleX = normalizedX.clamp(edge, 1 - edge);
    });
  }

  void _complete(bool success) {
    if (_data.completed) {
      return;
    }
    _data.completed = true;
    _tickTimer?.cancel();
    final elapsed = math.max(1, widget.progress.clock.elapsedMilliseconds);
    final scoreDelta = success
        ? 12 +
              _data.targetRallies * 3 -
              (_data.rallies - _data.targetRallies).abs() * 2
        : -6;
    widget.onCompleted(
      _BrainSplitLaneResult(
        success: success,
        milliseconds: elapsed,
        scoreDelta: scoreDelta,
        detail: success
            ? widget.spec.goalText
            : AppI18n(
                Localizations.localeOf(context).languageCode,
              ).t('toolbox.sleep.rhythm.missed'),
      ),
    );
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final progressText =
        '${math.min(_data.rallies, _data.targetRallies)}/${_data.targetRallies}';
    final progressValue = _data.rallies / math.max(1, _data.targetRallies);
    return _BrainSplitLaneFrame(
      accent: widget.spec.accent,
      title: widget.spec.title,
      subtitle: widget.spec.subtitle,
      completed: _data.completed,
      failed: _data.missed,
      progressText: progressText,
      progressValue: progressValue,
      statusText: _data.completed && !_data.missed
          ? i18n.t('toolbox.sleep.rhythm.completed')
          : _data.missed
          ? i18n.t('toolbox.sleep.rhythm.missed')
          : widget.running
          ? i18n.t(
              'inline.ui.pages.toolbox_human_tests_bimanual.drag_the_paddle_1ee28c',
            )
          : i18n.t('timerIdle'),
      denseFullscreen: widget.denseFullscreen,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          if (size.isEmpty) {
            return const SizedBox.shrink();
          }
          _arenaSize = size;
          final paddleWidth = widget.spec.paddleWidth;
          final paddleHeight = widget.spec.paddleHeight;
          const paddleY = 0.74;
          const controlY = 0.90;
          final ballRadius = size.shortestSide * widget.spec.ballRadius;
          final paddleLeft = (_data.paddleX - paddleWidth / 2) * size.width;
          final paddleTop = paddleY * size.height;
          return _LaneTouchSurface(
            enabled: widget.running && !_data.completed,
            onDown: (point) => _setPaddle(point.dx / size.width),
            onMove: (point) => _setPaddle(point.dx / size.width),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[
                        widget.spec.accent.withValues(alpha: 0.08),
                        Theme.of(context).colorScheme.surfaceContainerLowest,
                      ],
                    ),
                  ),
                ),
                for (var lane = 0; lane < 5; lane += 1)
                  Positioned(
                    left: 14,
                    right: 14,
                    top: size.height * (0.15 + lane * 0.16),
                    child: Container(
                      height: 1,
                      decoration: BoxDecoration(
                        color: widget.spec.accent.withValues(
                          alpha: lane.isEven ? 0.14 : 0.08,
                        ),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                for (final obstacle in widget.spec.bounceObstacles)
                  Positioned(
                    left:
                        obstacle.center.dx * size.width -
                        obstacle.radius * size.shortestSide,
                    top:
                        obstacle.center.dy * size.height -
                        obstacle.radius * size.shortestSide,
                    child: Container(
                      width: obstacle.radius * size.shortestSide * 2,
                      height: obstacle.radius * size.shortestSide * 2,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: widget.spec.accent.withValues(alpha: 0.18),
                        border: Border.all(
                          color: widget.spec.accent.withValues(alpha: 0.42),
                        ),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: widget.spec.accent.withValues(alpha: 0.10),
                            blurRadius: 12,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                    ),
                  ),
                Positioned(
                  key: const ValueKey('brain_split_paddle'),
                  left: paddleLeft,
                  top: paddleTop,
                  child: Container(
                    width: size.width * paddleWidth,
                    height: math.max(8.0, size.height * paddleHeight),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[
                          widget.spec.accent.withValues(alpha: 0.95),
                          widget.spec.accent.withValues(alpha: 0.58),
                        ],
                      ),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: widget.spec.accent.withValues(alpha: 0.22),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  left: 16,
                  right: 16,
                  top: size.height * controlY,
                  child: Container(
                    height: widget.denseFullscreen ? 16 : 22,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest
                          .withValues(alpha: 0.62),
                      border: Border.all(
                        color: widget.spec.accent.withValues(alpha: 0.20),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: (_data.paddleX * size.width - 8).clamp(
                    14.0,
                    math.max(14.0, size.width - 30),
                  ),
                  top: size.height * controlY - 3,
                  child: Container(
                    width: 16,
                    height: widget.denseFullscreen ? 22 : 28,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      color: widget.spec.accent.withValues(alpha: 0.36),
                    ),
                  ),
                ),
                for (final ball in _data.balls)
                  for (
                    var index = ball.trail.length - 1;
                    index >= 0;
                    index -= 1
                  )
                    Positioned(
                      left:
                          ball.trail[index].dx * size.width -
                          ballRadius * (0.35 + index * 0.045),
                      top:
                          ball.trail[index].dy * size.height -
                          ballRadius * (0.35 + index * 0.045),
                      child: Container(
                        width: ballRadius * (0.70 + index * 0.09),
                        height: ballRadius * (0.70 + index * 0.09),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: widget.spec.accent.withValues(
                            alpha: (0.07 + index * 0.018).clamp(0.04, 0.16),
                          ),
                        ),
                      ),
                    ),
                for (final ball in _data.balls)
                  Positioned(
                    left: ball.x * size.width - ballRadius,
                    top: ball.y * size.height - ballRadius,
                    child: Container(
                      width: ballRadius * 2,
                      height: ballRadius * 2,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: widget.spec.accent.withValues(alpha: 0.94),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: widget.spec.accent.withValues(alpha: 0.28),
                            blurRadius: 16,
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

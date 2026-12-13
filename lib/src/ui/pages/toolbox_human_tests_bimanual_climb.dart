part of 'toolbox_human_tests.dart';

class _BrainSplitClimbLane extends StatefulWidget {
  const _BrainSplitClimbLane({
    required this.spec,
    required this.running,
    required this.holdTargetMs,
    required this.onCompleted,
    required this.progress,
    this.denseFullscreen = false,
  });

  final _BrainSplitTaskSpec spec;
  final bool running;
  final int holdTargetMs;
  final ValueChanged<_BrainSplitLaneResult> onCompleted;
  final _BrainSplitLaneProgress progress;
  final bool denseFullscreen;

  @override
  State<_BrainSplitClimbLane> createState() => _BrainSplitClimbLaneState();
}

class _ClimbProgress {
  int levelIndex = 0;
  int targetSteps = 6;
  List<_BrainSplitJumpPlatform> platforms = <_BrainSplitJumpPlatform>[];
  double platformClock = 0;
  double chargeProgress = 0;
  double lastLandingCharge = 0;
  double jumpProgress = 0;
  double jumpStartX = 0.5;
  double jumpStartY = 0.88;
  double jumpTargetX = 0.5;
  double jumpTargetY = 0.5;
  bool charging = false;
  bool jumping = false;
  bool chargeAnnounced = false;
  bool completed = false;
  bool failed = false;
  int jumpStartMs = 0;
  bool landingWindow = false;
}

class _BrainSplitClimbLaneState extends State<_BrainSplitClimbLane> {
  late final _ClimbProgress _data;
  Timer? _platformTimer;
  int _chargeStartMs = 0;
  int get _now => widget.progress.clock.elapsedMilliseconds;

  @override
  void initState() {
    super.initState();
    final saved = widget.progress.climb;
    _data = saved ?? _ClimbProgress();
    if (saved == null) {
      widget.progress.climb = _data;
      _data.targetSteps = widget.spec.targetCount;
      _data.platforms = widget.spec.climbPlatforms;
      _data.platformClock = (widget.spec.seed % 17) * 0.071;
    }
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant _BrainSplitClimbLane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.running != widget.running) _syncTicker();
  }

  @override
  void dispose() {
    _platformTimer?.cancel();
    super.dispose();
  }

  void _syncTicker() {
    _platformTimer?.cancel();
    if (!widget.running || _data.completed) {
      _data.charging = false;
      _data.chargeProgress = 0;
      return;
    }
    _platformTimer = Timer.periodic(const Duration(milliseconds: 20), (_) {
      if (!mounted || !widget.running || _data.completed) return;
      final now = _now;
      final platform = _nextPlatform;
      if (platform == null) return;
      _data.platformClock = (widget.spec.seed % 17) * 0.071 + now / 1000;
      if (_data.jumping) {
        _data.jumpProgress = ((now - _data.jumpStartMs) / 420).clamp(0.0, 1.0);
        if (_data.jumpProgress >= 1) {
          _landJump(
            platform,
            _data.lastLandingCharge,
            _data.lastLandingCharge >= platform.requiredCharge,
          );
          return;
        }
      } else {
        _data.chargeProgress = _data.charging ? _chargeAt(now) : 0;
        final future = _platformCenterX(platform, ahead: .42);
        _data.landingWindow =
            _data.chargeProgress >= platform.requiredCharge &&
            (future - _platformCenterX(platform)).abs() <=
                platform.width / 2 + _landingTolerance(_data.chargeProgress);
        if (_data.charging && _data.landingWindow && !_data.chargeAnnounced) {
          _data.chargeAnnounced = true;
          HapticFeedback.selectionClick();
        }
      }
      setState(() {});
    });
  }

  double _chargeAt(int now) =>
      ((now - _chargeStartMs) / math.max(1, widget.holdTargetMs)).clamp(
        0.0,
        1.0,
      );

  void _beginCharge() {
    if (!widget.running || _data.completed || _data.jumping || _data.charging) {
      return;
    }
    _chargeStartMs = _now;
    _data.charging = true;
    _data.chargeAnnounced = false;
    _data.chargeProgress = 0;
    setState(() {});
  }

  void _cancelCharge() {
    if (!_data.charging) return;
    _data.charging = false;
    _data.chargeProgress = 0;
    _data.chargeAnnounced = false;
    setState(() {});
  }

  void _endCharge() {
    if (!widget.running ||
        !_data.charging ||
        _data.completed ||
        _data.jumping) {
      return;
    }
    _data.charging = false;
    _data.chargeProgress = 0;
    _attemptJump(_chargeAt(_now));
  }

  _BrainSplitJumpPlatform? get _nextPlatform {
    if (_data.levelIndex >= _data.platforms.length) {
      return null;
    }
    return _data.platforms[_data.levelIndex];
  }

  double _platformCenterX(
    _BrainSplitJumpPlatform platform, {
    double ahead = 0,
  }) {
    final left = 0.10 + platform.width / 2;
    final right = 0.90 - platform.width / 2;
    final mid = (left + right) / 2;
    final amplitude = math.max(0.02, (right - left) / 2);
    final phase =
        ((_data.platformClock + ahead) * platform.speed + platform.phase) *
        math.pi *
        2;
    return (mid + math.sin(phase) * amplitude).clamp(left, right).toDouble();
  }

  double _runnerX() {
    if (_data.levelIndex <= 0 || _data.platforms.isEmpty) {
      return 0.5;
    }
    final platform =
        _data.platforms[math.min(_data.levelIndex, _data.platforms.length) - 1];
    return _platformCenterX(platform);
  }

  double _landingTolerance(double chargeProgress) {
    final base = switch (widget.spec.difficulty) {
      _BimanualDifficulty.relaxed => 0.082,
      _BimanualDifficulty.standard => 0.064,
      _BimanualDifficulty.hard => 0.052,
      _BimanualDifficulty.expert => 0.042,
    };
    return base + chargeProgress.clamp(0.0, 1.0).toDouble() * 0.045;
  }

  double _levelY(int level) {
    return 0.88 - level * (0.72 / math.max(1, _data.targetSteps));
  }

  double _runnerRestY() {
    return _data.levelIndex <= 0 ? _levelY(0) : _levelY(_data.levelIndex);
  }

  Offset _currentRunnerPosition() {
    if (!_data.jumping) {
      return Offset(_runnerX(), _runnerRestY());
    }
    final t = Curves.easeOutCubic.transform(_data.jumpProgress.clamp(0.0, 1.0));
    final x = _data.jumpStartX + (_data.jumpTargetX - _data.jumpStartX) * t;
    final yLine = _data.jumpStartY + (_data.jumpTargetY - _data.jumpStartY) * t;
    final arc = math.sin(math.pi * t) * (0.12 + _data.lastLandingCharge * 0.05);
    return Offset(x, yLine - arc);
  }

  void _attemptJump(double chargeProgress) {
    if (!mounted || _data.completed) {
      return;
    }
    final platform = _nextPlatform;
    if (platform == null) {
      _complete(true);
      return;
    }
    final currentPosition = _currentRunnerPosition();
    final platformX = _platformCenterX(platform);
    _data.jumping = true;
    _data.jumpProgress = 0;
    _data.jumpStartX = currentPosition.dx;
    _data.jumpStartY = currentPosition.dy;

    _data.jumpTargetX = platformX;
    _data.jumpTargetY = _levelY(platform.level);
    _data.lastLandingCharge = chargeProgress;
    _data.jumpStartMs = _now;
    setState(() {});
  }

  void _landJump(
    _BrainSplitJumpPlatform platform,
    double chargeProgress,
    bool hasCharge,
  ) {
    final platformX = _platformCenterX(platform);
    final horizontalOk =
        (_data.jumpTargetX - platformX).abs() <=
        platform.width / 2 + _landingTolerance(chargeProgress);
    if (!hasCharge || !horizontalOk) {
      setState(() {
        _data.jumping = false;
        _data.jumpProgress = 1;
      });
      _complete(false);
      return;
    }
    setState(() {
      _data.jumping = false;
      _data.jumpProgress = 1;
      _data.levelIndex = math.min(_data.targetSteps, _data.levelIndex + 1);
      _data.lastLandingCharge = chargeProgress;
    });
    if (_data.levelIndex >= _data.targetSteps) {
      _complete(true);
      return;
    }
    HapticFeedback.selectionClick();
  }

  void _complete(bool success) {
    if (_data.completed) {
      return;
    }
    _data.completed = true;
    _data.failed = !success;
    _platformTimer?.cancel();
    final elapsed = math.max(1, _now);
    final scoreDelta = success
        ? 13 +
              _data.targetSteps * 3 +
              _data.platforms
                      .where((platform) => platform.requiredCharge > 0)
                      .length *
                  2
        : -6;
    widget.onCompleted(
      _BrainSplitLaneResult(
        success: success,
        milliseconds: elapsed,
        scoreDelta: scoreDelta,
        detail: success
            ? widget.spec.goalText
            : AppI18n(Localizations.localeOf(context).languageCode).t(
                'inline.ui.pages.toolbox_human_tests_bimanual.missed_platform_f12979',
              ),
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
        '${math.min(_data.levelIndex, _data.targetSteps)}/${_data.targetSteps}';
    final progressValue = _data.levelIndex / math.max(1, _data.targetSteps);
    final nextPlatform = _nextPlatform;
    final needCharge = (nextPlatform?.requiredCharge ?? 0) > 0;
    return _BrainSplitLaneFrame(
      accent: widget.spec.accent,
      title: widget.spec.title,
      subtitle: widget.spec.subtitle,
      completed: _data.completed,
      failed: _data.failed,
      progressText: progressText,
      progressValue: progressValue,
      statusText: _data.completed && !_data.failed
          ? i18n.t(
              'inline.ui.pages.toolbox_human_tests_bimanual.summit_reached_db4044',
            )
          : _data.failed
          ? i18n.t(
              'inline.ui.pages.toolbox_human_tests_bimanual.missed_platform_f12979',
            )
          : _data.jumping
          ? i18n.t(
              'inline.ui.pages.toolbox_human_tests_bimanual.airborne_d5dadd',
            )
          : _data.landingWindow
          ? i18n.t(
              _data.charging
                  ? 'toolbox.human.bimanual.release'
                  : 'inline.ui.pages.toolbox_human_tests_bimanual.tap_to_jump_908c79',
            )
          : _data.charging
          ? i18n.t(
              'inline.ui.pages.toolbox_human_tests_bimanual.chargeprogress_100_round_charge_f005e6',
              params: <String, Object?>{
                'chargeProgress': (_data.chargeProgress * 100).round(),
              },
            )
          : needCharge
          ? i18n.t(
              'inline.ui.pages.toolbox_human_tests_bimanual.hold_and_time_the_platform_852efa',
            )
          : i18n.t('toolbox.human.bimanual.wait'),
      denseFullscreen: widget.denseFullscreen,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          if (size.isEmpty) {
            return const SizedBox.shrink();
          }

          final baseY = size.height * 0.88;
          final summitY = size.height * 0.16;
          final levelSpacing =
              (baseY - summitY) / math.max(1, _data.targetSteps);
          double platformY(_BrainSplitJumpPlatform platform) {
            return baseY - platform.level * levelSpacing;
          }

          final runnerSize = math.min(
            widget.denseFullscreen ? 26.0 : 36.0,
            size.shortestSide * .15,
          );
          final runnerPosition = _currentRunnerPosition();
          final runnerX = runnerPosition.dx * size.width;
          final runnerY = runnerPosition.dy * size.height - runnerSize * 0.82;
          final targetX = nextPlatform == null
              ? runnerX
              : _platformCenterX(nextPlatform) * size.width;
          final targetY = nextPlatform == null
              ? summitY
              : platformY(nextPlatform);
          return _LaneTouchSurface(
            enabled: widget.running && !_data.completed,
            onDown: (_) => _beginCharge(),
            onUp: _endCharge,
            onCancel: _cancelCharge,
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
                Positioned(
                  left: 18,
                  right: 18,
                  top: summitY - 22,
                  child: Container(
                    height: 5,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      gradient: LinearGradient(
                        colors: <Color>[
                          widget.spec.accent.withValues(alpha: 0.10),
                          widget.spec.accent.withValues(alpha: 0.50),
                          widget.spec.accent.withValues(alpha: 0.10),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 18,
                  top: summitY - 42,
                  child: Icon(
                    Icons.flag_rounded,
                    color: widget.spec.accent.withValues(alpha: 0.78),
                    size: widget.denseFullscreen ? 18 : 24,
                  ),
                ),
                Positioned(
                  left: 20,
                  right: 20,
                  top: baseY,
                  child: Container(
                    height: 10,
                    decoration: BoxDecoration(
                      color: widget.spec.accent.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                for (final platform in _data.platforms)
                  Positioned(
                    left:
                        _platformCenterX(platform) * size.width -
                        platform.width * size.width / 2,
                    top: platformY(platform),
                    child: Container(
                      width: platform.width * size.width,
                      height: math.min(
                        platform.requiredCharge > 0 ? 12.0 : 10.0,
                        levelSpacing * .8,
                      ),
                      decoration: BoxDecoration(
                        color: platform == nextPlatform && _data.landingWindow
                            ? Theme.of(context).colorScheme.primary
                            : platform.level <= _data.levelIndex
                            ? widget.spec.accent.withValues(alpha: 0.36)
                            : platform.requiredCharge > 0
                            ? BimanualCoordinationTestPage._dangerAccent
                                  .withValues(alpha: 0.34)
                            : widget.spec.accent.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: widget.spec.accent.withValues(
                            alpha: platform.level == _data.levelIndex + 1
                                ? 0.58
                                : 0.18,
                          ),
                          width: platform.level == _data.levelIndex + 1 ? 2 : 1,
                        ),
                        boxShadow: <BoxShadow>[
                          if (platform.level == _data.levelIndex + 1)
                            BoxShadow(
                              color: widget.spec.accent.withValues(alpha: 0.24),
                              blurRadius: 12,
                              spreadRadius: 1,
                            ),
                        ],
                      ),
                      child: Center(
                        child: Container(
                          width: math.max(
                            18,
                            platform.width * size.width * 0.32,
                          ),
                          height: 2,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            color: Colors.white.withValues(alpha: 0.56),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (_data.charging && nextPlatform != null)
                  Positioned(
                    left: math.min(runnerX, targetX),
                    top: math.min(runnerY, targetY),
                    child: CustomPaint(
                      size: Size(
                        (runnerX - targetX).abs().clamp(0.0, size.width),
                        (runnerY - targetY).abs().clamp(0.0, size.height),
                      ),
                      painter: _ClimbJumpGuidePainter(
                        accent: widget.spec.accent,
                        progress: _data.chargeProgress,
                        flipX: targetX < runnerX,
                        flipY: targetY < runnerY,
                      ),
                    ),
                  ),
                Positioned(
                  left: (runnerX - runnerSize / 2).clamp(
                    8.0,
                    math.max(8.0, size.width - runnerSize - 8),
                  ),
                  top: runnerY.clamp(
                    0.0,
                    math.max(0.0, size.height - runnerSize),
                  ),
                  child: Container(
                    width: runnerSize,
                    height: runnerSize,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[
                          widget.spec.accent.withValues(alpha: 0.95),
                          widget.spec.accent.withValues(alpha: 0.55),
                        ],
                      ),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: widget.spec.accent.withValues(alpha: 0.22),
                          blurRadius: 14,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: <Widget>[
                        Icon(
                          _data.jumping
                              ? Icons.flight_takeoff_rounded
                              : _data.lastLandingCharge > 0.35
                              ? Icons.keyboard_double_arrow_up_rounded
                              : Icons.directions_run_rounded,
                          color: Colors.white,
                          size: widget.denseFullscreen ? 18 : 22,
                        ),
                        if (_data.failed)
                          Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: BimanualCoordinationTestPage
                                      ._dangerAccent
                                      .withValues(alpha: 0.78),
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (needCharge || _data.charging)
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 4,
                    child: LinearProgressIndicator(
                      value: _data.chargeProgress,
                      minHeight: 5,
                      borderRadius: BorderRadius.circular(4),
                      color: _data.landingWindow
                          ? Theme.of(context).colorScheme.primary
                          : widget.spec.accent,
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

class _ClimbJumpGuidePainter extends CustomPainter {
  const _ClimbJumpGuidePainter({
    required this.accent,
    required this.progress,
    required this.flipX,
    required this.flipY,
  });

  final Color accent;
  final double progress;
  final bool flipX;
  final bool flipY;

  @override
  void paint(Canvas canvas, Size size) {
    final start = Offset(flipX ? size.width : 0, flipY ? size.height : 0);
    final end = Offset(flipX ? 0 : size.width, flipY ? 0 : size.height);
    final control = Offset(
      size.width / 2,
      flipY ? size.height * 0.08 : size.height * 0.92,
    );
    final path = Path()
      ..moveTo(start.dx, start.dy)
      ..quadraticBezierTo(control.dx, control.dy, end.dx, end.dy);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0 + progress.clamp(0.0, 1.0) * 3.0
      ..strokeCap = StrokeCap.round
      ..color = accent.withValues(alpha: 0.22 + progress * 0.38);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _ClimbJumpGuidePainter oldDelegate) {
    return oldDelegate.accent != accent ||
        oldDelegate.progress != progress ||
        oldDelegate.flipX != flipX ||
        oldDelegate.flipY != flipY;
  }
}

part of 'toolbox_human_tests.dart';

enum _BimanualMode { arcade, splitBrain, conductor }

enum _BimanualDifficulty { relaxed, standard, hard, expert }

enum _BimanualLane { left, right, both }

enum _BimanualRule { tap, hold, mirror, decoy }

enum _BimanualSide { left, right }

enum _BimanualTaskType { trace, bounce, climb }

enum _BrainSplitFullscreenAction { settings, reset, report, stop, exit }

enum _BrainSplitTracePattern {
  mixed,
  zigzag,
  wave,
  star,
  spiral,
  box,
  steps,
  loop,
  triangle,
  square,
  rectangle,
  circle,
  trapezoid,
  diamond,
  polyhedron,
}

enum _BrainSplitTraceLineStyle { solid, dashed, dotted, ribbon }

enum _BrainSplitTraceSegmentMode { straight, curved, random }

class _BrainSplitBounceObstacle {
  const _BrainSplitBounceObstacle({required this.center, required this.radius});

  final Offset center;
  final double radius;
}

class _BrainSplitJumpPlatform {
  const _BrainSplitJumpPlatform({
    required this.level,
    required this.width,
    required this.speed,
    required this.phase,
    required this.requiredCharge,
  });

  final int level;
  final double width;
  final double speed;
  final double phase;
  final double requiredCharge;
}

class _BrainSplitBallState {
  const _BrainSplitBallState({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    this.trail = const <Offset>[],
  });

  final double x;
  final double y;
  final double vx;
  final double vy;
  final List<Offset> trail;

  _BrainSplitBallState copyWith({
    double? x,
    double? y,
    double? vx,
    double? vy,
    List<Offset>? trail,
  }) {
    return _BrainSplitBallState(
      x: x ?? this.x,
      y: y ?? this.y,
      vx: vx ?? this.vx,
      vy: vy ?? this.vy,
      trail: trail ?? this.trail,
    );
  }
}

class BimanualCoordinationTestPage extends StatelessWidget {
  const BimanualCoordinationTestPage({super.key});

  static const Color _accent = Color(0xFFD08A3A);
  static const Color _leftAccent = Color(0xFF4D8C9E);
  static const Color _rightAccent = Color(0xFFD08A3A);
  static const Color _traceAccent = Color(0xFF73A7C4);
  static const Color _bounceAccent = Color(0xFFF0A85A);
  static const Color _climbAccent = Color(0xFFB96D5A);
  static const Color _dangerAccent = Color(0xFFC45C55);

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    return _HumanTestScaffold(
      dedicatedFullscreen: true,
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.bimanual_coordination_a59f9d',
      ),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.run_different_mini_games_on_both_sides_at_once_for_split_829e83',
      ),
      accent: _accent,
      icon: Icons.pan_tool_alt_rounded,
      status: i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.next_enter_landscape_fullscreen_and_push_both_sides_forw_f2d249',
      ),
      child: const _BimanualBrainSplitGame(),
    );
  }
}

class _BrainSplitTaskSpec {
  const _BrainSplitTaskSpec({
    required this.type,
    required this.title,
    required this.subtitle,
    required this.goalText,
    required this.accent,
    required this.seed,
    this.difficulty = _BimanualDifficulty.standard,
    this.tracePattern = _BrainSplitTracePattern.zigzag,
    this.traceLineStyle = _BrainSplitTraceLineStyle.solid,
    this.traceNodeCount = 5,
    this.traceThreshold = 0.12,
    this.targetCount = 5,
    this.speedScale = 1,
    this.ballRadius = 0.044,
    this.ballCount = 1,
    this.collisionAcceleration = false,
    this.paddleWidth = 0.28,
    this.paddleHeight = 0.045,
    this.traceSegmentMode = _BrainSplitTraceSegmentMode.straight,
    this.traceMinAngleDegrees = 35,
    this.traceColorSegments = false,
    this.platformWidth = 0.32,
    this.platformWidthRandomness = 0.08,
    this.bounceObstacles = const <_BrainSplitBounceObstacle>[],
    this.climbPlatforms = const <_BrainSplitJumpPlatform>[],
  });

  final _BimanualTaskType type;
  final String title;
  final String subtitle;
  final String goalText;
  final Color accent;
  final int seed;
  final _BimanualDifficulty difficulty;
  final _BrainSplitTracePattern tracePattern;
  final _BrainSplitTraceLineStyle traceLineStyle;
  final int traceNodeCount;
  final double traceThreshold;
  final int targetCount;
  final double speedScale;
  final double ballRadius;
  final int ballCount;
  final bool collisionAcceleration;
  final double paddleWidth;
  final double paddleHeight;
  final _BrainSplitTraceSegmentMode traceSegmentMode;
  final double traceMinAngleDegrees;
  final bool traceColorSegments;
  final double platformWidth;
  final double platformWidthRandomness;
  final List<_BrainSplitBounceObstacle> bounceObstacles;
  final List<_BrainSplitJumpPlatform> climbPlatforms;
}

class _BrainSplitRoundPlan {
  const _BrainSplitRoundPlan({
    required this.label,
    required this.left,
    required this.right,
    required this.leftActive,
    required this.rightActive,
    required this.durationMs,
    required this.syncWindowMs,
  });

  final String label;
  final _BrainSplitTaskSpec left;
  final _BrainSplitTaskSpec right;
  final bool leftActive;
  final bool rightActive;
  final int durationMs;
  final int syncWindowMs;

  int get activeLaneCount => (leftActive ? 1 : 0) + (rightActive ? 1 : 0);
}

class _BrainSplitLaneResult {
  const _BrainSplitLaneResult({
    required this.success,
    required this.milliseconds,
    required this.scoreDelta,
    required this.detail,
  });

  final bool success;
  final int milliseconds;
  final int scoreDelta;
  final String detail;
}

class _BrainSplitRoundRecord {
  const _BrainSplitRoundRecord({
    required this.plan,
    required this.left,
    required this.right,
    required this.roundMilliseconds,
    required this.scoreDelta,
    required this.syncGapMs,
  });

  final _BrainSplitRoundPlan plan;
  final _BrainSplitLaneResult left;
  final _BrainSplitLaneResult right;
  final int roundMilliseconds;
  final int scoreDelta;
  final int syncGapMs;
}

class _BrainSplitLaneProgress {
  _BrainSplitLaneProgress(this.clock);

  final Stopwatch clock;
  _TraceProgress? trace;
  _BounceProgress? bounce;
  _ClimbProgress? climb;
}

class _BimanualBrainSplitGame extends StatefulWidget {
  const _BimanualBrainSplitGame();

  @override
  State<_BimanualBrainSplitGame> createState() =>
      _BimanualBrainSplitGameState();
}

class _BimanualBrainSplitGameState extends State<_BimanualBrainSplitGame>
    with WidgetsBindingObserver {
  static const Color _accent = BimanualCoordinationTestPage._accent;
  static const Color _rightAccent = BimanualCoordinationTestPage._rightAccent;
  static const Color _traceAccent = BimanualCoordinationTestPage._traceAccent;
  static const Color _bounceAccent = BimanualCoordinationTestPage._bounceAccent;
  static const Color _climbAccent = BimanualCoordinationTestPage._climbAccent;
  static const Color _dangerAccent = BimanualCoordinationTestPage._dangerAccent;
  static const List<int> _timeLimitPresetsMs = <int>[
    0,
    180000,
    300000,
    600000,
    900000,
  ];
  final Stopwatch _roundStopwatch = Stopwatch();
  final List<_BrainSplitRoundRecord> _records = <_BrainSplitRoundRecord>[];
  final _HumanTestViewSignal _viewSignal = _HumanTestViewSignal();

  Timer? _roundTimer;
  Timer? _advanceTimer;
  Timer? _sessionTimer;

  _BimanualTaskType _leftTaskType = _BimanualTaskType.bounce;
  _BimanualTaskType _rightTaskType = _BimanualTaskType.bounce;
  _BimanualDifficulty _difficulty = _BimanualDifficulty.standard;
  _BrainSplitTracePattern _tracePattern = _BrainSplitTracePattern.mixed;
  _BrainSplitTraceLineStyle _traceLineStyle = _BrainSplitTraceLineStyle.solid;
  _BrainSplitTraceSegmentMode _traceSegmentMode =
      _BrainSplitTraceSegmentMode.straight;
  _BrainSplitRoundPlan? _plan;
  _BrainSplitLaneResult? _leftResult;
  _BrainSplitLaneResult? _rightResult;
  int _roundCount = 12;
  int _timeLimitMs = 0;
  int _roundIndex = 0;
  int _score = 0;
  int _combo = 0;
  int _bestCombo = 0;
  int _mistakes = 0;
  int _leftWins = 0;
  int _rightWins = 0;
  int _syncWindowMs = 260;
  int _holdTargetMs = 420;
  int _paceLevel = 2;
  int _traceNodeCount = 6;
  int _bounceBallCount = 1;
  int _bounceTargetRallies = 6;
  int _climbStepCount = 7;
  int _climbPlatformSpeedLevel = 2;
  double _traceMinAngleDegrees = 42;
  double _bounceSpeedScale = 1.08;
  double _bounceBallRadius = 0.043;
  double _bouncePaddleWidth = 0.26;
  double _bouncePaddleHeight = 0.045;
  double _climbPlatformWidth = 0.32;
  double _climbPlatformWidthRandomness = 0.08;
  int _serial = 0;
  bool _running = false;
  bool _done = false;
  bool _roundSettled = false;
  bool _fullscreenOpening = false;
  bool _fullscreenAutoLaunched = false;
  bool _bounceCollisionAcceleration = false;
  bool _traceColorSegments = false;
  bool _infiniteMode = false;
  bool _singleSidePractice = false;
  _BimanualSide _practiceSide = _BimanualSide.left;
  AppI18n _i18n = AppI18n('en');

  final Stopwatch _sessionStopwatch = Stopwatch();
  late _BrainSplitLaneProgress _leftProgress = _BrainSplitLaneProgress(
    _roundStopwatch,
  );
  late _BrainSplitLaneProgress _rightProgress = _BrainSplitLaneProgress(
    _roundStopwatch,
  );
  bool _paused = false;
  bool _visible = false;
  bool _interrupted = false;
  bool _settingsChanged = false;

  int _readySeconds = 0;
  bool get _active => _running && !_paused;
  bool get _playing => _active && _readySeconds == 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeAutoOpenFullscreen();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _i18n = AppI18n(Localizations.localeOf(context).languageCode);
  }

  int get _laneSuccessCount => _records.fold<int>(
    0,
    (sum, record) =>
        sum +
        (record.plan.leftActive && record.left.success ? 1 : 0) +
        (record.plan.rightActive && record.right.success ? 1 : 0),
  );

  int get _activeLaneAttemptCount =>
      _records.fold<int>(0, (sum, record) => sum + record.plan.activeLaneCount);

  double get _accuracy {
    final attempts = _activeLaneAttemptCount;
    if (attempts == 0) {
      return 0;
    }
    return _laneSuccessCount / attempts;
  }

  int get _averageMs {
    final successfulLaneTimes = <int>[
      for (final record in _records) ...<int>[
        if (record.plan.leftActive && record.left.success)
          record.left.milliseconds,
        if (record.plan.rightActive && record.right.success)
          record.right.milliseconds,
      ],
    ];
    if (successfulLaneTimes.isEmpty) {
      return 0;
    }
    final total = successfulLaneTimes.fold<int>(0, (sum, value) => sum + value);
    return (total / successfulLaneTimes.length).round();
  }

  int get _averageSyncGap {
    final items = _records
        .where(
          (item) =>
              item.plan.leftActive &&
              item.plan.rightActive &&
              item.left.success &&
              item.right.success,
        )
        .toList(growable: false);
    if (items.isEmpty) {
      return 0;
    }
    final total = items.fold<int>(0, (sum, item) => sum + item.syncGapMs);
    return (total / items.length).round();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sessionStopwatch.stop();
    _cancelTimers();
    _cancelSessionTimer();
    _roundStopwatch
      ..stop()
      ..reset();
    _viewSignal.dispose();
    super.dispose();
  }

  void _notifyView() {
    _viewSignal.markNeedsBuild();
  }

  void _updateView(VoidCallback update) {
    setState(update);
    _notifyView();
  }

  void _cancelTimers() {
    _roundTimer?.cancel();
    _advanceTimer?.cancel();
  }

  void _cancelSessionTimer() {
    _sessionTimer?.cancel();
    _sessionTimer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed &&
        _visible &&
        _running &&
        !_interrupted) {
      _interrupted = true;
      if (_paused) {
        // A menu or settings dialog can already be holding the clock.
        _notifyView();
      } else {
        _pause();
      }
    }
  }

  void _pause() {
    if (!_active) return;
    _cancelTimers();
    _cancelSessionTimer();
    _roundStopwatch.stop();
    _sessionStopwatch.stop();
    _updateView(() => _paused = true);
  }

  void _resume({bool manual = false}) {
    if (!mounted || !_running || !_visible || !_paused) return;
    if (manual) _interrupted = false;
    if (_interrupted) return;
    _updateView(() => _paused = false);
    if (_settingsChanged || _roundSettled) {
      _beginRound();
    } else {
      _prepare(_readySeconds > 0 ? 3 : 1);
    }
  }

  // The lanes render a stationary preview. Both clocks and physics start together.
  void _prepare(int seconds) {
    _cancelSessionTimer();
    _sessionStopwatch.stop();
    _updateView(() => _readySeconds = seconds);
    _advanceTimer?.cancel();
    _advanceTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || !_visible || !_active) {
        timer.cancel();
        return;
      }
      _updateView(() => _readySeconds--);
      if (_readySeconds > 0) return;
      timer.cancel();
      _sessionStopwatch.start();
      _roundStopwatch.start();
      _scheduleRound();
      _scheduleSession();
    });
  }

  void _scheduleSession() {
    _cancelSessionTimer();
    if (_timeLimitMs > 0 && _playing) {
      _sessionTimer = Timer(
        Duration(
          milliseconds: _timeLimitMs - _sessionStopwatch.elapsedMilliseconds,
        ),
        _expireSession,
      );
    }
  }

  void _scheduleRound() {
    final plan = _plan;
    if (!_playing || plan == null) return;
    _roundTimer = Timer(
      Duration(
        milliseconds: plan.durationMs - _roundStopwatch.elapsedMilliseconds,
      ),
      () {
        if (mounted && _playing && !_roundSettled) {
          _settleRound(timeout: true);
        }
      },
    );
  }

  void _maybeAutoOpenFullscreen() {
    if (!mounted || _fullscreenAutoLaunched || _fullscreenOpening) {
      return;
    }
    if (kIsWeb || const bool.fromEnvironment('FLUTTER_TEST')) {
      return;
    }
    _fullscreenAutoLaunched = true;
    unawaited(_openFullscreen(autoStart: true));
  }

  bool _isSideActive(_BimanualSide side) {
    return !_singleSidePractice || side == _practiceSide;
  }

  _BrainSplitLaneResult _practiceRestResult(AppI18n i18n) {
    return _BrainSplitLaneResult(
      success: true,
      milliseconds: 0,
      scoreDelta: 0,
      detail: i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.single_side_rest_ad9f60',
      ),
    );
  }

  void _start() {
    _reset();
    _interrupted = false;
    _running = true;
    _beginRound();
  }

  void _reset() {
    _cancelTimers();
    _sessionStopwatch
      ..stop()
      ..reset();
    _paused = false;
    _readySeconds = 0;
    _settingsChanged = false;
    _cancelSessionTimer();
    _roundStopwatch
      ..stop()
      ..reset();
    _updateView(() {
      _records.clear();
      _plan = null;
      _leftResult = null;
      _rightResult = null;
      _roundIndex = 0;
      _score = 0;
      _combo = 0;
      _bestCombo = 0;
      _mistakes = 0;
      _leftWins = 0;
      _rightWins = 0;
      _running = false;
      _done = false;
      _roundSettled = false;
      _serial += 1;
    });
  }

  Future<void> _openFullscreen({required bool autoStart}) async {
    if (_fullscreenOpening) {
      return;
    }
    _fullscreenOpening = true;
    try {
      await _enterHumanTestLandscapeFullscreen();
      if (!mounted) {
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) =>
              _BrainSplitFullscreenView(state: this, autoStart: autoStart),
        ),
      );
    } finally {
      _visible = false;
      if (mounted) _pause();
      await _exitHumanTestFullscreen();
      _fullscreenOpening = false;
      if (mounted) {
        _updateView(() {});
      }
    }
  }

  // A voluntary stop has no verdict for an unfinished lane.
  void _stopChallenge() {
    if (!_running) return;
    _finish();
  }

  void _beginRound() {
    if (!mounted || !_running) {
      return;
    }
    if (!_infiniteMode && _roundIndex >= _roundCount) {
      _finish();
      return;
    }
    _cancelTimers();
    final prepareSeconds = _roundIndex == 0 || _settingsChanged ? 3 : 1;
    final plan = _buildRoundPlan();
    _updateView(() {
      _settingsChanged = false;
      _plan = plan;
      _leftProgress = _BrainSplitLaneProgress(_roundStopwatch);
      _rightProgress = _BrainSplitLaneProgress(_roundStopwatch);
      _leftResult = plan.leftActive ? null : _practiceRestResult(_i18n);
      _rightResult = plan.rightActive ? null : _practiceRestResult(_i18n);
      _roundSettled = false;
      _serial += 1;
      _roundStopwatch
        ..stop()
        ..reset();
    });
    _prepare(prepareSeconds);
  }

  void _recordLaneResult(
    int token,
    _BimanualSide side,
    _BrainSplitLaneResult result,
  ) {
    if (!_playing || _roundSettled || token != _serial) return;
    if (side == _BimanualSide.left
        ? _leftResult != null
        : _rightResult != null) {
      return;
    }
    _updateView(() {
      if (side == _BimanualSide.left) {
        _leftResult = result;
      } else {
        _rightResult = result;
      }
    });
    // A miss on one side must never count as a miss on the other.
    if (_leftResult != null && _rightResult != null) {
      _settleRound(timeout: false);
    }
  }

  void _expireSession() {
    if (!mounted || !_running) {
      return;
    }
    if (_roundSettled) {
      _finish();
      return;
    }
    _settleRound(timeout: true, finishImmediately: true);
  }

  void _settleRound({required bool timeout, bool finishImmediately = false}) {
    if (!_running || _roundSettled) {
      return;
    }
    _roundSettled = true;
    _cancelTimers();
    _roundStopwatch.stop();
    final plan = _plan;
    if (plan == null) {
      return;
    }
    final elapsed = math.max(1, _roundStopwatch.elapsedMilliseconds);
    final left =
        _leftResult ??
        _missingLaneResult(
          success: false,
          milliseconds: elapsed,
          detail: timeout
              ? _i18n.t('toolbox.miniGames.match3.report.time_up')
              : _i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.incomplete_a6a8ef',
                ),
        );
    final right =
        _rightResult ??
        _missingLaneResult(
          success: false,
          milliseconds: elapsed,
          detail: timeout
              ? _i18n.t('toolbox.miniGames.match3.report.time_up')
              : _i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.incomplete_a6a8ef',
                ),
        );
    final leftSuccess = !plan.leftActive || left.success;
    final rightSuccess = !plan.rightActive || right.success;
    final bothActive = plan.leftActive && plan.rightActive;
    final bothSuccess = leftSuccess && rightSuccess;
    final syncGapMs = bothSuccess && bothActive
        ? (left.milliseconds - right.milliseconds).abs()
        : 0;
    final syncBonus =
        bothSuccess && bothActive && syncGapMs <= plan.syncWindowMs
        ? 10 - (syncGapMs * 9 / plan.syncWindowMs).round()
        : 0;
    final roundScore = math.max(
      -_score,
      left.scoreDelta + right.scoreDelta + syncBonus,
    );
    _updateView(() {
      _records.add(
        _BrainSplitRoundRecord(
          plan: plan,
          left: left,
          right: right,
          roundMilliseconds: elapsed,
          scoreDelta: roundScore,
          syncGapMs: syncGapMs,
        ),
      );
      _score = math.max(0, _score + roundScore);
      if (bothSuccess) {
        _combo += 1;
        _bestCombo = math.max(_bestCombo, _combo);
      } else {
        _combo = 0;
        _mistakes +=
            (plan.leftActive && !left.success ? 1 : 0) +
            (plan.rightActive && !right.success ? 1 : 0);
      }
      if (plan.leftActive && left.success) {
        _leftWins += 1;
      }
      if (plan.rightActive && right.success) {
        _rightWins += 1;
      }
      _roundIndex += 1;
      _done =
          finishImmediately || (!_infiniteMode && _roundIndex >= _roundCount);
      _running = !_done;
      _plan = null;
      _leftResult = null;
      _rightResult = null;
      _serial += 1;
    });
    HapticFeedback.lightImpact();
    if (_done) {
      _finish();
      return;
    }
    _advanceTimer = Timer(const Duration(milliseconds: 540), () {
      if (!mounted) {
        return;
      }
      if (_done) {
        _finish();
      } else if (_running) {
        _beginRound();
      }
    });
  }

  _BrainSplitLaneResult _missingLaneResult({
    required bool success,
    required int milliseconds,
    required String detail,
  }) {
    return _BrainSplitLaneResult(
      success: success,
      milliseconds: milliseconds,
      scoreDelta: success ? 0 : -6,
      detail: detail,
    );
  }

  void _finish({BuildContext? reportContext}) {
    _cancelTimers();
    _cancelSessionTimer();
    _sessionStopwatch.stop();
    _roundStopwatch
      ..stop()
      ..reset();
    _updateView(() {
      _running = false;
      _paused = false;
      _readySeconds = 0;
      _plan = null;
      _serial++;
      _done = true;
    });
    unawaited(_showReport(reportContext));
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final plan = _plan;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: <Widget>[
            _HumanActionButton(
              label: _fullscreenOpening
                  ? i18n.t(
                      'inline.ui.pages.toolbox_human_tests_bimanual.opening_5e686d',
                    )
                  : _running
                  ? i18n.t(
                      'inline.ui.pages.toolbox_human_tests_bimanual.return_fullscreen_ef99d0',
                    )
                  : i18n.t(
                      'inline.ui.pages.toolbox_human_tests_bimanual.fullscreen_start_8cf42f',
                    ),
              icon: Icons.fullscreen_rounded,
              onPressed: _fullscreenOpening
                  ? null
                  : () => unawaited(_openFullscreen(autoStart: !_running)),
            ),
            _BrainSplitActionMenuButton(
              state: this,
              i18n: i18n,
              fullscreen: false,
            ),
          ],
        ),
        const SizedBox(height: 12),
        _HumanMetricWrap(
          metrics: <(String, String)>[
            (i18n.t('progress'), _progressLabel(i18n)),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_bimanual.time_limit_441287',
              ),
              _timeLimitLabel(i18n, _timeLimitMs),
            ),
            (i18n.t('inline.plan295.life.score.e58eff17f23d'), '$_score'),
            (
              i18n.t('inline.ui.pages.toolbox_human_tests_action.combo_e9df71'),
              '$_combo',
            ),
            (
              i18n.t('inline.ui.pages.practice_review_page.accuracy_8cf5a1'),
              _records.isEmpty ? '-' : '${(_accuracy * 100).round()}%',
            ),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_bimanual.avg_lane_time_b43435',
              ),
              _averageMs == 0 ? '-' : _formatMilliseconds(_averageMs),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _HumanPanel(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  _HumanPill(
                    text:
                        '${_taskLabel(i18n, _leftTaskType)} / ${_taskLabel(i18n, _rightTaskType)}',
                    accent: _accent,
                  ),
                  if (_singleSidePractice)
                    _HumanPill(
                      text: i18n.t(
                        'inline.ui.pages.toolbox_human_tests_bimanual.sidelabel_i18n_practiceside_practice_c556b5',
                        params: <String, Object?>{
                          'sideLabelPracticeSide': _sideLabel(
                            i18n,
                            _practiceSide,
                          ),
                        },
                      ),
                      accent: _rightAccent,
                    ),
                  _HumanPill(
                    text: _difficultyLabel(i18n, _difficulty),
                    accent: _dangerAccent,
                  ),
                  if (plan != null)
                    _HumanPill(text: plan.label, accent: _traceAccent),
                  _HumanPill(
                    text:
                        '${i18n.t('inline.ui.pages.toolbox_human_tests_bimanual.sync_16bba2')} $_syncWindowMs ms',
                    accent: _rightAccent,
                  ),
                  _HumanPill(
                    text:
                        '${i18n.t('inline.ui.pages.toolbox_human_tests_bimanual.charge_041900')} $_holdTargetMs ms',
                    accent: _climbAccent,
                  ),
                  _HumanPill(
                    text: _timeLimitLabel(i18n, _timeLimitMs),
                    accent: _dangerAccent,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                plan == null
                    ? i18n.t(
                        'inline.ui.pages.toolbox_human_tests_bimanual.both_hands_default_to_bounce_freely_combine_trace_bounce_9a8099',
                      )
                    : i18n.t(
                        'inline.ui.pages.toolbox_human_tests_bimanual.plan_left_goaltext_plan_right_goaltext_finish_both_sides_d37668',
                        params: <String, Object?>{
                          'planLeftGoalText': plan.left.goalText,
                          'planRightGoalText': plan.right.goalText,
                        },
                      ),
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(height: 1.35),
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (_records.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          _BrainSplitRecentPanel(records: _records, i18n: i18n),
        ],
      ],
    );
  }

  Future<void> _showReport([BuildContext? dialogContext]) async {
    if (!mounted || _records.isEmpty) {
      return;
    }
    final resume = _active;
    _pause();
    final targetContext = dialogContext ?? context;
    final i18n = AppI18n(Localizations.localeOf(targetContext).languageCode);
    await showDialog<void>(
      context: targetContext,
      builder: (context) => _BrainSplitReportDialog(
        i18n: i18n,
        records: List<_BrainSplitRoundRecord>.unmodifiable(_records),
        score: _score,
        bestCombo: _bestCombo,
        mistakes: _mistakes,
        leftWins: _leftWins,
        rightWins: _rightWins,
        averageMs: _averageMs,
        averageSyncGap: _averageSyncGap,
        accuracy: _accuracy,
      ),
    );
    if (resume) _resume();
  }

  Future<void> _showSettingsDialog(BuildContext context) async {
    final resume = _active;
    _pause();
    await showDialog<void>(
      context: context,
      builder: (_) => _BrainSplitFullscreenSettingsDialog(state: this),
    );
    if (resume) _resume();
  }
}

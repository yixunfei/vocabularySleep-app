part of 'toolbox_human_tests.dart';

class BalanceTestPage extends StatefulWidget {
  const BalanceTestPage({super.key});

  @override
  State<BalanceTestPage> createState() => _BalanceTestPageState();
}

class _BalanceTestPageState extends State<BalanceTestPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _accent = Color(0xFF7AE3BC);
  static const _background = Color(0xFF0D1513);
  static const _zero = ToolboxHumanBalanceTilt(xDegrees: 0, yDegrees: 0);

  final _controller = ToolboxHumanBalanceController();
  final _frame = ValueNotifier<int>(0);
  final _available = ValueNotifier<bool>(false);
  late final _ticker = createTicker(_tick);
  Duration _lastFrame = Duration.zero;
  StreamSubscription<AccelerometerEvent>? _sensor;
  (double, double, double)? _sample;
  ToolboxBalanceCalibration? _calibration;
  Orientation? _orientation;
  bool _manualRequested = false;
  bool _paused = false;
  bool _dialogOpen = false;
  int? _goal = 30;
  ToolboxHumanBalanceTilt _tilt = _zero;
  int? _pointer;
  Offset? _origin;

  bool get _manual => !_available.value || _manualRequested;
  ToolboxHumanBalanceState get _state => _controller.state;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_enterHumanTestFullscreen());
    _listen();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final orientation = MediaQuery.orientationOf(context);
    if (_orientation != orientation) {
      _orientation = orientation;
      _calibration = null;
      _sample = null;
      _stopInput();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _listen();
      return;
    }
    unawaited(_sensor?.cancel());
    _sensor = null;
    _sample = null;
    _calibration = null;
    setState(_stopInput);
    _available.value = false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    unawaited(_sensor?.cancel());
    _available.dispose();
    _frame.dispose();
    unawaited(_exitHumanTestFullscreen());
    super.dispose();
  }

  void _listen() {
    if (!_supportsHumanTestOrientationLock() || _sensor != null) return;
    try {
      _sensor =
          accelerometerEventStream(
                samplingPeriod: const Duration(milliseconds: 20),
              )
              .where(
                (e) =>
                    e.x.isFinite &&
                    e.y.isFinite &&
                    e.z.isFinite &&
                    e.x * e.x + e.y * e.y + e.z * e.z > 1,
              )
              .timeout(const Duration(seconds: 2))
              .listen(
                _onSensor,
                onError: (_) => _sensorLost(),
                onDone: _sensorLost,
                cancelOnError: true,
              );
    } on MissingPluginException {
      _sensorLost();
    } on PlatformException {
      _sensorLost();
    }
  }

  void _sensorLost() {
    if (!mounted) return;
    _sensor = null;
    _sample = null;
    _calibration = null;
    if (!_available.value) return;
    setState(() {
      if (!_manual) _stopInput();
      _available.value = false;
    });
  }

  void _onSensor(AccelerometerEvent event) {
    if (!mounted) return;
    final last = _sample;
    double filter(double? previous, double next) =>
        previous == null ? next : previous + 0.32 * (next - previous);
    final sample = (
      filter(last?.$1, event.x),
      filter(last?.$2, event.y),
      filter(last?.$3, event.z),
    );
    _sample = sample;
    if (!_available.value) {
      setState(() {
        // Don't switch a live manual attempt when the first sample arrives late.
        if (_state.running && !_paused) _manualRequested = true;
        _available.value = true;
      });
    }
    if (_manual || !_state.running || _paused) return;
    final calibration = _calibration ??= _calibrate(sample);
    _tilt = calibration.read(sample.$1, sample.$2, sample.$3);
  }

  ToolboxBalanceCalibration _calibrate((double, double, double) sample) =>
      ToolboxBalanceCalibration(
        x: sample.$1,
        y: sample.$2,
        z: sample.$3,
        landscape: _orientation == Orientation.landscape,
      );

  void _stopInput() {
    _ticker.stop();
    _paused = _state.running;
    _pointer = null;
    _origin = null;
    _tilt = _zero;
  }

  void _toggle() {
    if (_state.running && !_paused) {
      setState(_stopInput);
      return;
    }
    setState(() {
      if (!_state.running) _controller.start(targetSeconds: _goal);
      _paused = false;
      _tilt = _zero;
      final sample = _sample;
      _calibration = sample == null ? null : _calibrate(sample);
      _lastFrame = Duration.zero;
      _ticker.start();
    });
  }

  void _reset() {
    setState(() {
      _controller.reset();
      _stopInput();
    });
  }

  void _tick(Duration elapsed) {
    final delta = elapsed - _lastFrame;
    _lastFrame = elapsed;
    if (delta > const Duration(seconds: 1)) {
      setState(_stopInput);
      return;
    }
    _controller.tick(
      dtSeconds: delta.inMicroseconds / Duration.microsecondsPerSecond,
      tiltXDegrees: _tilt.xDegrees,
      tiltYDegrees: _tilt.yDegrees,
    );
    if (_state.running) {
      _frame.value++;
    } else {
      _ticker.stop();
      _pointer = null;
      _origin = null;
      setState(() {});
      unawaited(_showReport());
    }
  }

  void _beginDrag(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _origin = event.localPosition;
    _tilt = _zero;
  }

  void _drag(PointerMoveEvent event, double radius) {
    if (event.pointer != _pointer || _origin == null) return;
    final delta = event.localPosition - _origin!;
    final scale =
        ToolboxHumanBalanceController.maxTiltDegrees /
        math.max(radius, delta.distance);
    _tilt = ToolboxHumanBalanceTilt(
      xDegrees: delta.dx * scale,
      yDegrees: delta.dy * scale,
    );
  }

  void _endDrag(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _origin = null;
    _tilt = _zero;
  }

  void _adjustAxis({double? x, double? y}) {
    if (_pointer != null) return;
    _tilt = ToolboxHumanBalanceTilt(
      xDegrees: x ?? _tilt.xDegrees,
      yDegrees: y ?? _tilt.yDegrees,
    );
    _frame.value++;
  }

  Future<void> _settings() async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    if (_state.running) setState(_stopInput);
    try {
      await showDialog<void>(
        context: context,
        builder: (context) => ValueListenableBuilder<bool>(
          valueListenable: _available,
          builder: (context, available, _) => StatefulBuilder(
            builder: (context, refresh) => _BalanceOptions(
              available: available,
              manual: _manual,
              goal: _goal,
              running: _state.running,
              onManual: (manual) {
                setState(() {
                  _manualRequested = manual;
                  _tilt = _zero;
                });
                refresh(() {});
              },
              onGoal: (goal) {
                setState(() => _goal = goal);
                refresh(() {});
              },
            ),
          ),
        ),
      );
    } finally {
      _dialogOpen = false;
    }
  }

  Future<void> _showReport() async {
    if (_dialogOpen || _state.elapsedSeconds <= 0) return;
    _dialogOpen = true;
    if (_state.running) setState(_stopInput);
    final snapshot = _state;
    try {
      final again = await showDialog<bool>(
        context: context,
        builder: (_) => _BalanceReport(state: snapshot),
      );
      if (mounted &&
          again == true &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _toggle();
      }
    } finally {
      _dialogOpen = false;
    }
  }

  String _status(AppI18n i18n) {
    if (_state.fallen) return i18n.t('toolbox.human.balance.state.fallen');
    if (_state.completed) return i18n.t('toolbox.human.balance.state.won');
    if (_paused) return i18n.t('practice.recovery.paused');
    if (_state.running) {
      return _manual
          ? i18n.t('toolbox.human.balance.state.dragging')
          : i18n.t('toolbox.human.balance.state.running');
    }
    return _manual
        ? i18n.t('toolbox.human.balance.state.drag')
        : i18n.t('toolbox.human.balance.state.ready');
  }

  Widget _stage() => LayoutBuilder(
    builder: (context, box) => _HumanPointerDragBoundary(
      key: const ValueKey('balance_stage'),
      enabled: _manual && _state.running && !_paused,
      onPointerDown: _beginDrag,
      onPointerMove: (event) => _drag(
        event,
        (box.biggest.shortestSide * 0.32).clamp(48.0, 120.0).toDouble(),
      ),
      onPointerUp: _endDrag,
      onPointerCancel: _endDrag,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: RepaintBoundary(
          child: ValueListenableBuilder<int>(
            valueListenable: _frame,
            builder: (_, _, _) => CustomPaint(
              painter: _BalanceStagePainter(
                state: _state,
                tiltX: _tilt.xDegrees,
                tiltY: _tilt.yDegrees,
                accent: _accent,
                origin: _origin,
                radius: (box.biggest.shortestSide * 0.32)
                    .clamp(48.0, 120.0)
                    .toDouble(),
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final controls = _BalanceControls(
      i18n: i18n,
      status: _status(i18n),
      running: _state.running,
      paused: _paused,
      hasResult: _state.fallen || _state.completed,
      onToggle: _toggle,
      onReset: _reset,
      onReport: _showReport,
      indicators: ValueListenableBuilder<int>(
        valueListenable: _frame,
        builder: (_, _, _) => _BalanceIndicators(
          i18n: i18n,
          state: _state,
          goal: _goal,
          manual: _manual,
          enabled: _state.running && !_paused,
          tilt: _tilt,
          onTiltX: (value) => _adjustAxis(x: value),
          onTiltY: (value) => _adjustAxis(y: value),
        ),
      ),
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: _background,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
                child: Column(
                  children: [
                    _BalanceTopBar(
                      title: i18n.t('toolbox.human.balance.title'),
                      sensorLabel: _manual
                          ? i18n.t('toolbox.human.balance.sensor.manual')
                          : i18n.t('toolbox.human.balance.sensor.active'),
                      onSettings: _settings,
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, box) {
                          if (box.maxWidth >= 440 &&
                              box.maxWidth > box.maxHeight) {
                            return Row(
                              children: [
                                Expanded(child: _stage()),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: math.min(268, box.maxWidth * .49),
                                  child: controls,
                                ),
                              ],
                            );
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: _stage()),
                              const SizedBox(height: 8),
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: math.max(0, box.maxHeight - 120),
                                ),
                                child: controls,
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

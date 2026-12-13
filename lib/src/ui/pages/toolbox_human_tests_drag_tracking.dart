part of 'toolbox_human_tests.dart';

class FineDragTrackingTestPage extends StatefulWidget {
  const FineDragTrackingTestPage({super.key});

  static const Color _accent = Color(0xFF4E8B6B);

  @override
  State<FineDragTrackingTestPage> createState() =>
      _FineDragTrackingTestPageState();
}

class _FineDragTrackingTestPageState extends State<FineDragTrackingTestPage>
    with WidgetsBindingObserver {
  static const _accent = FineDragTrackingTestPage._accent;

  final _records = <_DragTrackRecord>[];
  _DragOptions _options = const _DragOptions();
  _DragOptions _played = const _DragOptions();
  int _seed = math.Random().nextInt(1 << 30);
  late _DragAttempt _attempt = _options.attempt(0, _seed);
  Timer? _transition;
  bool _running = false;
  bool _fullscreen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeMetrics() => _attempt.release();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _attempt.release();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _transition?.cancel();
    _attempt.dispose();
    if (_fullscreen) unawaited(_exitHumanTestFullscreen());
    super.dispose();
  }

  void _toggleFullscreen() {
    _attempt.release();
    setState(() => _fullscreen = !_fullscreen);
    unawaited(
      _fullscreen ? _enterHumanTestFullscreen() : _exitHumanTestFullscreen(),
    );
  }

  void _configure(_DragOptions options, {bool reset = false}) {
    if (_running) return;
    setState(() {
      // Preserve the random route while previewing changes to the lane width.
      if (reset) _seed++;
      _options = options;
      _replaceAttempt(0);
    });
  }

  void _replaceAttempt(int round) {
    _attempt.dispose();
    _attempt = _options.attempt(round, _seed);
  }

  void _begin(PointerDownEvent event, Size size) {
    if (!_attempt.begin(event, size) || _running) return;
    setState(() {
      _played = _options;
      _records.clear();
      _running = true;
    });
  }

  void _move(PointerMoveEvent event, Size size) {
    if (!_running || !_attempt.move(event, size)) return;
    setState(() => _records.add(_attempt.record));
    if (_records.length == _played.rounds) {
      _finish();
      return;
    }
    _transition = Timer(const Duration(milliseconds: 620), () {
      if (mounted && _running) setState(() => _replaceAttempt(_records.length));
    });
  }

  void _finish() {
    _transition?.cancel();
    setState(() {
      _running = false;
      if (!_attempt.complete) _replaceAttempt(0);
    });
    if (_records.isNotEmpty) unawaited(_showReport());
  }

  Future<void> _showReport() async {
    if (_records.isEmpty || _attempt.held) return;
    await showDialog<void>(
      context: context,
      builder: (context) =>
          _DragReport(options: _played, records: List.unmodifiable(_records)),
    );
  }

  void _openOptions() {
    if (_running) return;
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    showDialog<void>(
      context: context,
      builder: (dialogContext) => _HumanDialog(
        title: Text(
          i18n.t(
            'inline.ui.pages.toolbox_human_tests_drag_tracking.drag_settings_9539df',
          ),
        ),
        accent: _accent,
        content: StatefulBuilder(
          builder: (context, updateDialog) => _DragOptionsForm(
            options: _options,
            onChanged: (options) {
              _configure(options);
              updateDialog(() {});
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(MaterialLocalizations.of(dialogContext).okButtonLabel),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    if (_fullscreen) {
      return PopScope<void>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _toggleFullscreen();
        },
        child: Scaffold(
          key: const ValueKey('fine-drag-fullscreen'),
          body: SafeArea(
            minimum: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: _playArea(i18n),
              ),
            ),
          ),
        ),
      );
    }
    return _HumanTestScaffold(
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_drag_tracking.fine_drag_tracking_85aebd',
      ),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests_drag_tracking.after_starting_drag_from_the_left_start_point_to_the_rig_7c7f58',
      ),
      accent: _accent,
      icon: Icons.gesture_rounded,
      status: _options.summary(i18n),
      dedicatedFullscreen: true,
      openFullscreen: _toggleFullscreen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _HumanPanel(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            child: _playArea(i18n),
          ),
          const SizedBox(height: 12),
          _HumanSettingsSection(
            title: i18n.t(
              'inline.ui.pages.toolbox_human_tests_drag_tracking.drag_settings_9539df',
            ),
            subtitle: _running
                ? i18n.t('toolbox.human.drag.settings_locked')
                : i18n.t(
                    'inline.ui.pages.toolbox_human_tests_drag_tracking.adjust_track_complexity_width_and_round_count_48debf',
                  ),
            child: _DragOptionsForm(
              options: _options,
              onChanged: _running ? null : _configure,
            ),
          ),
        ],
      ),
    );
  }

  Widget _playArea(AppI18n i18n) {
    return ListenableBuilder(
      listenable: _attempt,
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          final height = constraints.maxHeight;
          final hasStats = !_fullscreen || height >= 470;
          final compact = _fullscreen && height < 270;
          final hint = _hint(i18n);
          return Column(
            mainAxisSize: _fullscreen ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _toolbar(i18n),
              if (!compact) const SizedBox(height: 6),
              if (_fullscreen)
                Flexible(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: constraints.maxWidth * 1.25,
                    ),
                    child: _board(hint),
                  ),
                )
              else
                AspectRatio(aspectRatio: 1.45, child: _board(hint)),
              if (!compact) const SizedBox(height: 8),
              if (!_fullscreen || height > 155)
                _DragHint(
                  text: hint,
                  failed: _attempt.offTrack,
                  completed: _attempt.complete,
                  fullscreen: _fullscreen,
                ),
              if (hasStats) ...[
                const SizedBox(height: 10),
                _DragStats(attempt: _attempt),
              ],
            ],
          );
        },
      ),
    );
  }

  String _hint(AppI18n i18n) {
    if (_attempt.complete) {
      return _running
          ? i18n.t('toolbox.sleep.rhythm.completed')
          : i18n.t('toolbox.human.drag.finished');
    }
    if (_attempt.offTrack) return i18n.t('toolbox.human.drag.rejoin');
    if (_attempt.held) {
      return i18n.t(
        'inline.ui.pages.toolbox_human_tests_drag_tracking.drag_the_cursor_along_the_path_leaving_the_track_is_reco_1c60d0',
      );
    }
    if (_attempt.checkpoint > 0) return i18n.t('toolbox.human.drag.resume');
    return i18n.t(
      'inline.ui.pages.toolbox_human_tests_drag_tracking.next_hold_the_start_point_and_drag_along_the_track_008c1d',
    );
  }

  Widget _toolbar(AppI18n i18n) {
    final current = !_running && !_attempt.complete
        ? 1
        : _records.length + (_attempt.complete ? 0 : 1);
    final canReview =
        _records.isNotEmpty &&
        !_attempt.held &&
        !(_running && _attempt.complete);
    final progress = _attempt.complete
        ? 100
        : math.min(99, (_attempt.progress * 100).round());
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          if (_fullscreen)
            IconButton(
              key: const ValueKey('fine-drag-exit'),
              tooltip: i18n.t(
                'inline.plan294.zen_sand.exit_full_screen_8a439134',
              ),
              onPressed: _toggleFullscreen,
              icon: const Icon(Icons.fullscreen_exit_rounded),
            ),
          Expanded(
            child: Semantics(
              label: i18n.t(
                'roundProgress',
                params: {'current': current, 'total': _options.rounds},
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    const Icon(Icons.flag_outlined, size: 20),
                    const SizedBox(width: 4),
                    Text('$current/${_options.rounds}'),
                    const SizedBox(width: 12),
                    Text(
                      '$progress%',
                      key: const ValueKey('fine-drag-progress'),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_fullscreen)
            IconButton(
              key: const ValueKey('fine-drag-settings'),
              tooltip: _running
                  ? i18n.t('toolbox.human.drag.settings_locked')
                  : i18n.t('settings'),
              onPressed: _running ? null : _openOptions,
              icon: const Icon(Icons.tune_rounded),
            ),
          IconButton(
            key: const ValueKey('fine-drag-report'),
            tooltip: i18n.t(
              'inline.ui.pages.toolbox_human_tests_aim.view_report_05b6eb',
            ),
            onPressed: canReview ? _showReport : null,
            icon: const Icon(Icons.analytics_outlined),
          ),
          IconButton.filledTonal(
            key: const ValueKey('fine-drag-reset'),
            tooltip: _running ? i18n.t('stop') : i18n.t('appearanceReset'),
            onPressed: _attempt.held
                ? null
                : _running
                ? _finish
                : () => _configure(_options, reset: true),
            icon: Icon(_running ? Icons.stop_rounded : Icons.refresh_rounded),
          ),
        ],
      ),
    );
  }

  Widget _board(String hint) {
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return RepaintBoundary(
          child: Semantics(
            label: hint,
            child: _HumanPointerDragBoundary(
              enabled: !_attempt.complete,
              onPointerDown: (event) => _begin(event, size),
              onPointerMove: (event) => _move(event, size),
              onPointerUp: _attempt.release,
              onPointerCancel: _attempt.release,
              child: CustomPaint(
                key: const ValueKey<String>('fine-drag-track-stage'),
                painter: _DragTrackPainter(
                  course: _attempt.course(size),
                  cursor: _attempt.cursor,
                  checkpoint: _attempt.checkpoint,
                  trackWidth: _attempt.trackWidth,
                  offTrack: _attempt.offTrack,
                  colors: colors,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DragOptions {
  const _DragOptions({
    this.route = _DragRoute.random,
    this.difficulty = _DragTrackDifficulty.standard,
    this.rounds = 4,
    this.trackWidth = 28,
  });

  final _DragRoute route;
  final _DragTrackDifficulty difficulty;
  final int rounds;
  final double trackWidth;

  _DragOptions copyWith({
    _DragRoute? route,
    _DragTrackDifficulty? difficulty,
    int? rounds,
    double? trackWidth,
  }) => _DragOptions(
    route: route ?? this.route,
    difficulty: difficulty ?? this.difficulty,
    rounds: rounds ?? this.rounds,
    trackWidth: trackWidth ?? this.trackWidth,
  );

  _DragAttempt attempt(int round, int seed) => _DragAttempt(
    seed: seed,
    route: route,
    difficulty: difficulty,
    round: round,
    trackWidth: trackWidth,
  );

  String summary(AppI18n i18n) =>
      '${routeLabel(i18n, route)} · ${difficultyLabel(i18n, difficulty)} · ${trackWidth.round()} dp';

  static String routeLabel(AppI18n i18n, _DragRoute route) => switch (route) {
    _DragRoute.random => i18n.t(
      'inline.ui.pages.toolbox_human_tests_bimanual.random_722d44',
    ),
    _DragRoute.wave => i18n.t(
      'inline.ui.pages.toolbox_human_tests_bimanual.wave_825f43',
    ),
    _DragRoute.zigzag => i18n.t(
      'inline.ui.pages.toolbox_human_tests_bimanual.zigzag_6781df',
    ),
  };

  static String difficultyLabel(
    AppI18n i18n,
    _DragTrackDifficulty difficulty,
  ) => switch (difficulty) {
    _DragTrackDifficulty.gentle => i18n.t('practice.feedback.easy'),
    _DragTrackDifficulty.standard => i18n.t(
      'inline.ui.pages.toolbox_human_tests_bimanual.standard_b9acb5',
    ),
    _DragTrackDifficulty.expert => i18n.t(
      'inline.ui.pages.toolbox_human_tests_bimanual.expert_35af53',
    ),
  };
}

class _DragOptionsForm extends StatelessWidget {
  const _DragOptionsForm({required this.options, required this.onChanged});

  final _DragOptions options;
  final ValueChanged<_DragOptions>? onChanged;

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(i18n.t('toolbox.human.drag.route')),
        _choices(
          _DragRoute.values,
          options.route,
          (value) => _DragOptions.routeLabel(i18n, value),
          (value) => options.copyWith(route: value),
        ),
        const SizedBox(height: 10),
        Text(
          i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.difficulty_0f6c2f',
          ),
        ),
        _choices(
          _DragTrackDifficulty.values,
          options.difficulty,
          (value) => _DragOptions.difficultyLabel(i18n, value),
          (value) => options.copyWith(difficulty: value),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 12,
          children: [
            Text(
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_drag_tracking.track_width_7cdc94',
              ),
            ),
            Text(
              '${options.trackWidth.round()} dp',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
        Slider(
          value: options.trackWidth,
          min: 18,
          max: 38,
          divisions: 10,
          label: '${options.trackWidth.round()} dp',
          onChanged: onChanged == null
              ? null
              : (value) => onChanged!(options.copyWith(trackWidth: value)),
        ),
        Text(i18n.t('rounds')),
        _choices(
          const [1, 2, 3, 4, 5, 6],
          options.rounds,
          (value) => '$value',
          (value) => options.copyWith(rounds: value),
        ),
      ],
    );
  }

  Widget _choices<T>(
    List<T> values,
    T selected,
    String Function(T) label,
    _DragOptions Function(T) update,
  ) {
    return Wrap(
      spacing: 6,
      children: [
        for (final value in values)
          ChoiceChip(
            key: ValueKey('fine-drag-choice-$value'),
            label: Text(label(value)),
            selected: value == selected,
            showCheckmark: true,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            onSelected: onChanged == null
                ? null
                : (enabled) {
                    if (enabled) onChanged!(update(value));
                  },
          ),
      ],
    );
  }
}

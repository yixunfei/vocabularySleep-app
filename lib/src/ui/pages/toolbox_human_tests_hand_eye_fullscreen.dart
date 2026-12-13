part of 'toolbox_human_tests.dart';

class _JoystickFullscreenView extends StatefulWidget {
  const _JoystickFullscreenView({required this.state});

  final _JoystickHandEyeCardState state;

  @override
  State<_JoystickFullscreenView> createState() =>
      _JoystickFullscreenViewState();
}

class _JoystickFullscreenViewState extends State<_JoystickFullscreenView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fullscreenTicker;
  bool _statusExpanded = false;
  Offset? _joystickCenter;
  Offset? _fireCenter;
  int? _fullscreenJoystickPointer;
  Size _fullscreenJoystickControlSize = Size.zero;
  bool _practiceControlActive = false;

  _JoystickHandEyeCardState get state => widget.state;

  static const EdgeInsets _controlMargin = EdgeInsets.all(10);

  @override
  void initState() {
    super.initState();
    state._activateFullscreenMotionDriver();
    _fullscreenTicker = AnimationController(
      vsync: this,
      duration: const Duration(days: 1),
    )..addListener(_tick);
    state._viewSignal.addListener(_syncTicker);
    _syncTicker();
  }

  @override
  void dispose() {
    state._viewSignal.removeListener(_syncTicker);
    _fullscreenTicker
      ..removeListener(_tick)
      ..dispose();
    state._deactivateFullscreenMotionDriver();
    super.dispose();
  }

  void _tick() {
    state._tickCrosshairAt(
      _fullscreenTicker.lastElapsedDuration,
      allowPractice: _practiceControlActive,
    );
  }

  void _syncTicker() {
    final shouldRun = state._needsMotion || _fullscreenJoystickPointer != null;
    if (shouldRun && !_fullscreenTicker.isAnimating) {
      state._lastTick = Duration.zero;
      _fullscreenTicker.repeat();
      return;
    }
    if (!shouldRun && _fullscreenTicker.isAnimating) {
      _fullscreenTicker.stop();
    }
  }

  void _toggleStatus() {
    setState(() => _statusExpanded = !_statusExpanded);
  }

  Offset _clampControlCenter(
    Offset center,
    Size surfaceSize,
    Size controlSize, {
    EdgeInsets margin = _controlMargin,
  }) {
    final minX = margin.left + controlSize.width / 2;
    final maxX = math.max(
      minX,
      surfaceSize.width - margin.right - controlSize.width / 2,
    );
    final minY = margin.top + controlSize.height / 2;
    final maxY = math.max(
      minY,
      surfaceSize.height - margin.bottom - controlSize.height / 2,
    );
    return Offset(
      center.dx.clamp(minX, maxX).toDouble(),
      center.dy.clamp(minY, maxY).toDouble(),
    );
  }

  Offset _defaultJoystickCenter(Size surfaceSize, Size controlSize) {
    return Offset(
      _controlMargin.left + controlSize.width / 2,
      surfaceSize.height - _controlMargin.bottom - controlSize.height / 2,
    );
  }

  Offset _defaultFireCenter(Size surfaceSize, Size controlSize) {
    return Offset(
      surfaceSize.width - _controlMargin.right - controlSize.width / 2,
      surfaceSize.height - _controlMargin.bottom - controlSize.height / 2,
    );
  }

  EdgeInsets _sideZoneMargin(Size surfaceSize, {required bool leftSide}) {
    final horizontalSplit = surfaceSize.width >= surfaceSize.height;
    if (!horizontalSplit) {
      return const EdgeInsets.fromLTRB(10, 120, 10, 10);
    }
    final centerGap = surfaceSize.width * 0.52;
    return leftSide
        ? EdgeInsets.fromLTRB(
            _controlMargin.left,
            70,
            centerGap,
            _controlMargin.bottom,
          )
        : EdgeInsets.fromLTRB(
            centerGap,
            70,
            _controlMargin.right,
            _controlMargin.bottom,
          );
  }

  bool _isFireZone(Offset local, Size surfaceSize) {
    final horizontalSplit = surfaceSize.width >= surfaceSize.height;
    if (horizontalSplit) {
      return local.dx >= surfaceSize.width * 0.52;
    }
    return local.dx > surfaceSize.width * 0.56 &&
        local.dy > surfaceSize.height * 0.40;
  }

  bool _isJoystickZone(Offset local, Size surfaceSize) {
    final horizontalSplit = surfaceSize.width >= surfaceSize.height;
    if (horizontalSplit) {
      return local.dx <= surfaceSize.width * 0.48;
    }
    return !_isFireZone(local, surfaceSize);
  }

  Offset _eventCenter(BuildContext surfaceContext, PointerEvent event) {
    final renderObject = surfaceContext.findRenderObject();
    if (renderObject is! RenderBox) {
      return event.localPosition;
    }
    return renderObject.globalToLocal(event.position);
  }

  Offset _resolveFullscreenJoystickVector(Offset pointerPosition) {
    final center = _joystickCenter;
    if (center == null || _fullscreenJoystickControlSize == Size.zero) {
      return Offset.zero;
    }
    final radius = _fullscreenJoystickControlSize.shortestSide / 2;
    if (radius <= 0) {
      return Offset.zero;
    }
    final raw = (pointerPosition - center) / radius;
    final distance = raw.distance;
    if (distance <= 1.8) {
      return raw;
    }
    return raw / distance * 1.8;
  }

  void _handleJoystickFieldDown(
    BuildContext surfaceContext,
    PointerDownEvent event,
    Size surfaceSize,
    Size controlSize,
  ) {
    if (_fullscreenJoystickPointer != null) {
      return;
    }
    final local = _eventCenter(surfaceContext, event);
    if (!_isJoystickZone(local, surfaceSize)) {
      return;
    }
    final center = _clampControlCenter(
      local,
      surfaceSize,
      controlSize,
      margin: _sideZoneMargin(surfaceSize, leftSide: true),
    );
    setState(() {
      _fullscreenJoystickPointer = event.pointer;
      _joystickCenter = center;
      _fullscreenJoystickControlSize = controlSize;
      _practiceControlActive = !state._running;
    });
    state._lastTick = null;
    state._setJoystickVector(Offset.zero);
    _syncTicker();
  }

  void _handleFullscreenFieldDown(
    BuildContext surfaceContext,
    PointerDownEvent event,
    Size surfaceSize,
    Size joystickControlSize,
    Size fireControlSize,
  ) {
    final local = _eventCenter(surfaceContext, event);
    if (_isFireZone(local, surfaceSize)) {
      _moveFireControl(surfaceContext, event, surfaceSize, fireControlSize);
      if (state._running) {
        state._fire();
      }
      return;
    }
    if (_isJoystickZone(local, surfaceSize)) {
      _handleJoystickFieldDown(
        surfaceContext,
        event,
        surfaceSize,
        joystickControlSize,
      );
    }
  }

  void _handleJoystickFieldMove(
    BuildContext surfaceContext,
    PointerMoveEvent event,
  ) {
    if (event.pointer != _fullscreenJoystickPointer) {
      return;
    }
    state._setJoystickVector(
      _resolveFullscreenJoystickVector(_eventCenter(surfaceContext, event)),
    );
  }

  void _handleJoystickFieldUp(PointerEvent event) {
    if (event.pointer != _fullscreenJoystickPointer) {
      return;
    }
    setState(() {
      _fullscreenJoystickPointer = null;
      _practiceControlActive = false;
    });
    state._setJoystickVector(Offset.zero);
    _syncTicker();
  }

  void _moveFireControl(
    BuildContext surfaceContext,
    PointerDownEvent event,
    Size surfaceSize,
    Size controlSize,
  ) {
    final local = _eventCenter(surfaceContext, event);
    if (!_isFireZone(local, surfaceSize)) {
      return;
    }
    setState(() {
      _fireCenter = _clampControlCenter(
        local,
        surfaceSize,
        controlSize,
        margin: _sideZoneMargin(surfaceSize, leftSide: false),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const ValueKey<String>('joystick_hand_eye_fullscreen_view'),
      backgroundColor: Colors.white,
      body: SafeArea(
        child: AnimatedBuilder(
          animation: state._viewSignal,
          builder: (context, _) {
            return LayoutBuilder(
              builder: (context, constraints) {
                final surfaceSize = Size(
                  constraints.maxWidth,
                  constraints.maxHeight,
                );
                final compact = surfaceSize.shortestSide < 380;
                final joystickSize = compact ? 96.0 : 124.0;
                final joystickControlSize = Size.square(joystickSize + 16);
                final fireHeight = compact ? 84.0 : 104.0;
                final fireControlSize = Size(
                  compact ? 118 : 142,
                  fireHeight + 16,
                );
                final joystickCenter = _clampControlCenter(
                  _joystickCenter ??
                      _defaultJoystickCenter(surfaceSize, joystickControlSize),
                  surfaceSize,
                  joystickControlSize,
                  margin: _sideZoneMargin(surfaceSize, leftSide: true),
                );
                final fireCenter = _clampControlCenter(
                  _fireCenter ??
                      _defaultFireCenter(surfaceSize, fireControlSize),
                  surfaceSize,
                  fireControlSize,
                  margin: _sideZoneMargin(surfaceSize, leftSide: false),
                );
                return Stack(
                  key: const ValueKey<String>(
                    'joystick_fullscreen_white_stage',
                  ),
                  children: <Widget>[
                    Positioned.fill(
                      child: _stageBox(
                        activePadding: EdgeInsets.fromLTRB(
                          12,
                          surfaceSize.width < 480 ? 114 : 70,
                          12,
                          12,
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: Listener(
                        behavior: HitTestBehavior.translucent,
                        onPointerDown: (event) => _handleFullscreenFieldDown(
                          context,
                          event,
                          surfaceSize,
                          joystickControlSize,
                          fireControlSize,
                        ),
                        onPointerMove: (event) =>
                            _handleJoystickFieldMove(context, event),
                        onPointerUp: _handleJoystickFieldUp,
                        onPointerCancel: _handleJoystickFieldUp,
                      ),
                    ),
                    Positioned(
                      top: compact ? 6 : 8,
                      left: compact ? 6 : 8,
                      right: compact ? 6 : 8,
                      child: SafeArea(
                        bottom: false,
                        child: _topFullscreenBar(
                          context,
                          compact: compact,
                          narrow: surfaceSize.width < 480,
                        ),
                      ),
                    ),
                    if (_fullscreenJoystickPointer != null)
                      _floatingControl(
                        key: const ValueKey<String>(
                          'joystick_fullscreen_left_controls',
                        ),
                        center: joystickCenter,
                        size: joystickControlSize,
                        onPointerDown: (event) => _handleJoystickFieldDown(
                          context,
                          event,
                          surfaceSize,
                          joystickControlSize,
                        ),
                        child: _joystickControl(size: joystickSize),
                      ),
                    _floatingControl(
                      key: const ValueKey<String>(
                        'joystick_fullscreen_right_controls',
                      ),
                      center: fireCenter,
                      size: fireControlSize,
                      onPointerDown: (event) => _moveFireControl(
                        context,
                        event,
                        surfaceSize,
                        fireControlSize,
                      ),
                      child: _fireControl(height: fireHeight),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _floatingControl({
    required Key key,
    required Offset center,
    required Size size,
    required ValueChanged<PointerDownEvent> onPointerDown,
    required Widget child,
  }) {
    return Positioned(
      left: center.dx - size.width / 2,
      top: center.dy - size.height / 2,
      width: size.width,
      height: size.height,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: onPointerDown,
        child: KeyedSubtree(key: key, child: child),
      ),
    );
  }

  Widget _topFullscreenBar(
    BuildContext context, {
    required bool compact,
    required bool narrow,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _closeButton(context),
            const SizedBox(width: 8),
            Expanded(
              child: _JoystickFullscreenStatusPeek(
                state: state,
                expanded: _statusExpanded,
                compact: compact,
                onToggle: _toggleStatus,
              ),
            ),
            if (!narrow) ...[
              const SizedBox(width: 8),
              _JoystickFullscreenSessionActions(state: state),
            ],
          ],
        ),
        if (narrow)
          Align(
            alignment: Alignment.centerRight,
            child: _JoystickFullscreenSessionActions(state: state),
          ),
        if (_statusExpanded) ...<Widget>[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: _JoystickFullscreenStatusPanel(
              state: state,
              compact: compact,
            ),
          ),
        ],
      ],
    );
  }

  Widget _stageBox({EdgeInsets activePadding = EdgeInsets.zero}) {
    return KeyedSubtree(
      key: const ValueKey<String>('joystick_fullscreen_stage_zone'),
      child: _JoystickPlayStage(
        state: state,
        showStartOverlay: false,
        showStageStatus: false,
        activePadding: activePadding,
        fullBleed: true,
        whiteSurface: true,
        heightForConstraints: (constraints) => constraints.maxHeight,
      ),
    );
  }

  Widget _closeButton(BuildContext context) {
    return _HumanTestFullscreenIconButton(
      onPressed: () => Navigator.of(context).pop(),
      icon: Icons.close_rounded,
      tooltip: MaterialLocalizations.of(context).closeButtonLabel,
    );
  }

  Widget _fireControl({required double height}) {
    return _HumanTestFullscreenPanel(
      opacity: 0.42,
      shadowOpacity: 0.06,
      padding: const EdgeInsets.all(6),
      child: _JoystickFullscreenFireButton(state: state, height: height),
    );
  }

  Widget _joystickControl({required double size}) {
    return Center(
      child: _HandEyeJoystickPad(
        key: const ValueKey<String>('joystick_fullscreen_pad'),
        vector: state._joystickVector,
        enabled: true,
        size: size,
        fullscreenStyle: true,
        onChanged: state._setJoystickVector,
      ),
    );
  }
}

class _JoystickFullscreenStatusPeek extends StatelessWidget {
  const _JoystickFullscreenStatusPeek({
    required this.state,
    required this.expanded,
    required this.compact,
    required this.onToggle,
  });

  final _JoystickHandEyeCardState state;
  final bool expanded;
  final bool compact;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final progress = state._mode == _JoystickTestMode.timed
        ? _formatSeconds(state._remainingTenths / 10)
        : '${state._hits}/${state._targetGoal}';
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: compact ? 250 : 480),
      child: _HumanTestFullscreenPanel(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        child: InkWell(
          key: const ValueKey<String>('joystick_fullscreen_status_toggle'),
          borderRadius: BorderRadius.circular(18),
          onTap: onToggle,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                expanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                color: _JoystickHandEyeCardState._accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  i18n.t(
                    'inline.ui.pages.toolbox_human_tests_hand_eye_fullscreen.progress_progress_hits_state_hits_29c6de',
                    params: <String, Object?>{
                      'progress': progress,
                      'hits': state._hits,
                    },
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _JoystickFullscreenStatusPanel extends StatelessWidget {
  const _JoystickFullscreenStatusPanel({
    required this.state,
    required this.compact,
  });

  final _JoystickHandEyeCardState state;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final accuracy = state._shots == 0
        ? null
        : state._hits / state._shots * 100;
    final progress = state._mode == _JoystickTestMode.timed
        ? _formatSeconds(state._remainingTenths / 10)
        : '${state._hits}/${state._targetGoal}';
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: compact ? 250 : 480),
      child: _HumanTestFullscreenPanel(
        key: const ValueKey<String>('joystick_fullscreen_status_panel'),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 10 : 12,
          vertical: compact ? 8 : 10,
        ),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            _HumanTestFullscreenMetric(
              label: i18n.t('progress'),
              value: progress,
              accent: _JoystickHandEyeCardState._accent,
            ),
            _HumanTestFullscreenMetric(
              label: i18n.t(
                'inline.ui.pages.toolbox_human_tests_action.hits_fe10b3',
              ),
              value: '${state._hits}',
              accent: _JoystickHandEyeCardState._accent,
            ),
            _HumanTestFullscreenMetric(
              label: i18n.t(
                'inline.ui.pages.toolbox_human_tests_bimanual.miss_7876fa',
              ),
              value: '${state._shotsOff}',
              accent: _JoystickHandEyeCardState._accent,
            ),
            if (!compact)
              _HumanTestFullscreenMetric(
                label: i18n.t(
                  'inline.ui.pages.practice_review_page.accuracy_8cf5a1',
                ),
                value: accuracy == null ? '-' : '${accuracy.round()}%',
                accent: _JoystickHandEyeCardState._accent,
              ),
          ],
        ),
      ),
    );
  }
}

class _JoystickFullscreenSessionActions extends StatelessWidget {
  const _JoystickFullscreenSessionActions({required this.state});

  final _JoystickHandEyeCardState state;

  Future<void> _showSettings(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => _JoystickFullscreenSettingsDialog(state: state),
    );
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final reportEnabled = state._done;
    return _HumanTestFullscreenPanel(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          IconButton(
            key: const ValueKey<String>('joystick_fullscreen_start_button'),
            tooltip: state._running
                ? i18n.t('inline.ui.pages.practice_session_page.finish_10bd36')
                : i18n.t('toolbox.breathing.start'),
            onPressed: state._running ? state._finish : state._start,
            icon: Icon(
              state._running ? Icons.stop_rounded : Icons.play_arrow_rounded,
            ),
          ),
          IconButton(
            key: const ValueKey<String>('joystick_fullscreen_reset_button'),
            tooltip: i18n.t('appearanceReset'),
            onPressed: state._reset,
            icon: const Icon(Icons.restart_alt_rounded),
          ),
          IconButton(
            key: const ValueKey<String>('joystick_fullscreen_settings_button'),
            tooltip: i18n.t('settings'),
            onPressed: state._running ? null : () => _showSettings(context),
            icon: const Icon(Icons.tune_rounded),
          ),
          IconButton(
            key: const ValueKey<String>('joystick_fullscreen_report_button'),
            tooltip: i18n.t('toolbox.sleep.assist.reportCard'),
            onPressed: reportEnabled ? state._showJoystickReport : null,
            icon: const Icon(Icons.assessment_rounded),
          ),
        ],
      ),
    );
  }
}

class _JoystickFullscreenSettingsDialog extends StatelessWidget {
  const _JoystickFullscreenSettingsDialog({required this.state});

  final _JoystickHandEyeCardState state;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: state._viewSignal,
      builder: (context, _) {
        final i18n = AppI18n(Localizations.localeOf(context).languageCode);
        return _HumanDialog(
          key: const ValueKey<String>('joystick_fullscreen_settings_dialog'),
          title: Text(
            i18n.t(
              'inline.ui.pages.toolbox_human_tests_hand_eye_fullscreen.joystick_settings_00005b',
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _HumanSettingsSection(
                initiallyExpanded: true,
                title: i18n.t(
                  'inline.ui.pages.toolbox_human_tests_hand_eye_fullscreen.joystick_settings_00005b',
                ),
                subtitle: i18n.t(
                  'inline.ui.pages.toolbox_human_tests_hand_eye_fullscreen.test_mode_crosshair_response_speed_and_respawn_timing_c4a9dd',
                ),
                child: state._buildJoystickSettings(i18n),
              ),
              const SizedBox(height: 12),
              _HumanSettingsSection(
                title: i18n.t(
                  'inline.ui.pages.toolbox_human_tests_hand_eye_fullscreen.target_movement_settings_6a2aa5',
                ),
                subtitle: i18n.t(
                  'inline.ui.pages.toolbox_human_tests_hand_eye_fullscreen.off_by_default_keeps_targets_moving_after_spawn_for_hard_b87d42',
                ),
                child: state._buildJoystickMovementSettings(i18n),
              ),
              const SizedBox(height: 12),
              _HumanSettingsSection(
                title: i18n.t(
                  'inline.ui.pages.toolbox_human_tests_hand_eye_fullscreen.advanced_interference_7d48f7',
                ),
                subtitle: i18n.t(
                  'inline.ui.pages.toolbox_human_tests_hand_eye_fullscreen.off_by_default_color_coded_false_targets_may_appear_arou_0283f8',
                ),
                child: state._buildJoystickDistractorSettings(i18n),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(MaterialLocalizations.of(context).closeButtonLabel),
            ),
          ],
        );
      },
    );
  }
}

class _JoystickFullscreenFireButton extends StatelessWidget {
  const _JoystickFullscreenFireButton({
    required this.state,
    required this.height,
  });

  final _JoystickHandEyeCardState state;
  final double height;

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final colorScheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: height,
      child: FilledButton.icon(
        key: const ValueKey<String>('joystick_fullscreen_fire_button'),
        onPressed: state._running ? state._fire : null,
        icon: const Icon(Icons.my_location_rounded, size: 28),
        label: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            i18n.t(
              'inline.ui.pages.toolbox_human_tests_hand_eye_fullscreen.fire_a0fc54',
            ),
          ),
        ),
        style: FilledButton.styleFrom(
          backgroundColor: colorScheme.surface.withValues(alpha: 0.62),
          foregroundColor: _JoystickHandEyeCardState._accent,
          disabledBackgroundColor: colorScheme.surface.withValues(alpha: 0.34),
          disabledForegroundColor: colorScheme.onSurfaceVariant.withValues(
            alpha: 0.60,
          ),
          shadowColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          padding: EdgeInsets.symmetric(
            horizontal: 12,
            vertical: height < 92 ? 10 : 14,
          ),
          minimumSize: Size.fromHeight(height),
          textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          side: BorderSide(
            color: _JoystickHandEyeCardState._accent.withValues(alpha: 0.28),
          ),
        ),
      ),
    );
  }
}

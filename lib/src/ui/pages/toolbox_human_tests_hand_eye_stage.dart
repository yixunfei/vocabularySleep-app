part of 'toolbox_human_tests.dart';

class _HandEyeFullscreenView extends StatefulWidget {
  const _HandEyeFullscreenView({required this.state});

  final _HandEyeCoordinationCardState state;

  @override
  State<_HandEyeFullscreenView> createState() => _HandEyeFullscreenViewState();
}

class _HandEyeFullscreenViewState extends State<_HandEyeFullscreenView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fullscreenTicker;

  _HandEyeCoordinationCardState get state => widget.state;

  @override
  void initState() {
    super.initState();
    state._pauseTargetMotionDriverForFullscreen();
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
    state._resumeTargetMotionDriverAfterFullscreen();
    super.dispose();
  }

  void _tick() {
    if (state._active && state._phase == _HandEyePhase.visible) {
      state._notifyView();
    }
  }

  void _syncTicker() {
    final shouldRun = state._active && state._phase == _HandEyePhase.visible;
    if (shouldRun && !_fullscreenTicker.isAnimating) {
      _fullscreenTicker.repeat();
      return;
    }
    if (!shouldRun && _fullscreenTicker.isAnimating) {
      _fullscreenTicker.stop();
    }
  }

  Future<void> _showSettings() async {
    if (state._active) state._pause();
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    await showDialog<void>(
      context: context,
      builder: (context) => AnimatedBuilder(
        animation: state._viewSignal,
        builder: (context, _) => _HumanDialog(
          key: const ValueKey('hand_eye_fullscreen_settings_panel'),
          title: Text(
            i18n.t(
              'inline.ui.pages.toolbox_human_tests_hand_eye_parts.fullscreen_settings_c69bba',
            ),
          ),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (state._settingsLocked) ...[
                Text(
                  i18n.t(
                    'inline.ui.pages.toolbox_human_tests_hand_eye_parts.adjust_before_starting_or_after_finishing_running_tests_483ff6',
                  ),
                ),
                const SizedBox(height: 12),
              ],
              _HumanSettingsSection(
                initiallyExpanded: true,
                title: i18n.t(
                  'inline.ui.pages.toolbox_human_tests_hand_eye_parts.target_settings_7eb6ea',
                ),
                child: state._buildTargetSettings(i18n),
              ),
              const SizedBox(height: 12),
              _HumanSettingsSection(
                title: i18n.t(
                  'inline.ui.pages.toolbox_human_tests_hand_eye_fullscreen.advanced_interference_7d48f7',
                ),
                child: state._buildDistractorSettings(i18n),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(MaterialLocalizations.of(context).closeButtonLabel),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    return Scaffold(
      key: const ValueKey('hand_eye_fullscreen_view'),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: state._viewSignal,
          builder: (context, _) => LayoutBuilder(
            builder: (context, bounds) {
              final wide = bounds.maxWidth >= 560;
              final controls = _actions(i18n, wide);
              final metrics = _metrics(i18n, wide);
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.fullscreen_exit_rounded),
                          tooltip: i18n.t(
                            'inline.plan294.zen_sand.exit_full_screen_8a439134',
                          ),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                        Expanded(child: metrics),
                        IconButton(
                          key: const ValueKey(
                            'hand_eye_fullscreen_settings_button',
                          ),
                          icon: const Icon(Icons.tune_rounded),
                          tooltip: i18n.t(
                            'inline.ui.pages.toolbox_human_tests_hand_eye_parts.fullscreen_settings_c69bba',
                          ),
                          onPressed: _showSettings,
                        ),
                        if (wide) controls,
                      ],
                    ),
                  ),
                  Expanded(
                    child: _HandEyePlayStage(
                      state: state,
                      heightForConstraints: (constraints) =>
                          constraints.maxHeight,
                      fullscreen: true,
                    ),
                  ),
                  if (!wide)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: controls,
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _actions(AppI18n i18n, bool compact) {
    final resetLabel = i18n.t('appearanceReset');
    final primaryLabel = state._primaryActionLabel(i18n);
    const startKey = ValueKey('hand_eye_fullscreen_start_button');
    const resetKey = ValueKey('hand_eye_fullscreen_reset_button');
    return Row(
      mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
      children: [
        if (compact)
          IconButton.filled(
            key: startKey,
            tooltip: primaryLabel,
            onPressed: state._handlePrimaryAction,
            icon: Icon(state._primaryActionIcon()),
          )
        else
          Expanded(
            child: _HumanActionButton(
              key: startKey,
              label: primaryLabel,
              icon: state._primaryActionIcon(),
              onPressed: state._handlePrimaryAction,
            ),
          ),
        const SizedBox(width: 6),
        if (compact)
          IconButton(
            key: resetKey,
            tooltip: resetLabel,
            onPressed: state._reset,
            icon: const Icon(Icons.restart_alt_rounded),
          )
        else
          Expanded(
            child: OutlinedButton(
              key: resetKey,
              onPressed: state._reset,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: Text(resetLabel),
            ),
          ),
        if (state._phase == _HandEyePhase.done)
          IconButton(
            tooltip: i18n.t('toolbox.sleep.assist.reportCard'),
            icon: const Icon(Icons.assessment_outlined),
            onPressed: state._showCompletionReport,
          ),
      ],
    );
  }

  Widget _metrics(AppI18n i18n, bool wide) {
    final theme = Theme.of(context);
    final values = [
      (i18n.t('rounds'), '${state._results.length}/${state._roundCount}'),
      (
        i18n.t('inline.ui.pages.toolbox_human_tests_action.hits_fe10b3'),
        '${state._successes}',
      ),
      (
        i18n.t(
          'inline.ui.pages.toolbox_human_tests_hand_eye_parts.blanks_84a873',
        ),
        '${state._totalBlankTaps}',
      ),
      if (wide)
        (
          i18n.t(
            'inline.ui.pages.toolbox_human_tests_hand_eye_parts.avg_d1da1a',
          ),
          state._averageReaction == null
              ? '-'
              : _formatMilliseconds(state._averageReaction!.inMilliseconds),
        ),
    ];
    return Row(
      children: [
        for (final (label, value) in values)
          Expanded(
            child: Tooltip(
              message: '$label · $value',
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.labelSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      value,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

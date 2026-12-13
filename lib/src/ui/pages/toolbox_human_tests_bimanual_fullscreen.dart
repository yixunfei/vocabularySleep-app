part of 'toolbox_human_tests.dart';

class _BrainSplitActionMenuButton extends StatelessWidget {
  const _BrainSplitActionMenuButton({
    required this.state,
    required this.i18n,
    required this.fullscreen,
    this.onExit,
  });

  final _BimanualBrainSplitGameState state;
  final AppI18n i18n;
  final bool fullscreen;
  final VoidCallback? onExit;

  @override
  Widget build(BuildContext context) {
    final reportEnabled = state._records.isNotEmpty;
    final actionKey = fullscreen
        ? const ValueKey<String>('brain_split_fullscreen_menu_button')
        : const ValueKey<String>('brain_split_menu_button');
    return PopupMenuButton<_BrainSplitFullscreenAction>(
      key: actionKey,
      tooltip: i18n.t('inline.ui.module.module_access.more_25e68b'),
      icon: const Icon(Icons.more_vert_rounded),
      onOpened: state._pause,
      onCanceled: () => state._resume(),
      onSelected: (action) async {
        switch (action) {
          case _BrainSplitFullscreenAction.settings:
            await state._showSettingsDialog(context);
            break;
          case _BrainSplitFullscreenAction.reset:
            state._reset();
            break;
          case _BrainSplitFullscreenAction.report:
            await state._showReport(context);
            break;
          case _BrainSplitFullscreenAction.stop:
            if (state._running) {
              state._stopChallenge();
            }
            break;
          case _BrainSplitFullscreenAction.exit:
            onExit?.call();
            return;
        }
        state._resume();
      },
      itemBuilder: (context) => <PopupMenuEntry<_BrainSplitFullscreenAction>>[
        PopupMenuItem<_BrainSplitFullscreenAction>(
          value: _BrainSplitFullscreenAction.settings,
          child: Text(i18n.t('settings')),
        ),
        PopupMenuItem<_BrainSplitFullscreenAction>(
          value: _BrainSplitFullscreenAction.reset,
          child: Text(i18n.t('appearanceReset')),
        ),
        if (reportEnabled)
          PopupMenuItem<_BrainSplitFullscreenAction>(
            value: _BrainSplitFullscreenAction.report,
            child: Text(i18n.t('toolbox.sleep.assist.reportCard')),
          ),
        if (state._running || fullscreen) const PopupMenuDivider(),
        if (state._running)
          PopupMenuItem<_BrainSplitFullscreenAction>(
            value: _BrainSplitFullscreenAction.stop,
            enabled: state._running,
            child: Text(
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_bimanual.stop_challenge_887d44',
              ),
            ),
          ),
        if (fullscreen)
          PopupMenuItem<_BrainSplitFullscreenAction>(
            value: _BrainSplitFullscreenAction.exit,
            child: Text(
              i18n.t('inline.plan295.life.exit_fullscreen.9afc176b038f'),
            ),
          ),
      ],
    );
  }
}

class _BrainSplitFullscreenView extends StatefulWidget {
  const _BrainSplitFullscreenView({
    required this.state,
    required this.autoStart,
  });

  final _BimanualBrainSplitGameState state;
  final bool autoStart;

  @override
  State<_BrainSplitFullscreenView> createState() =>
      _BrainSplitFullscreenViewState();
}

class _BrainSplitFullscreenViewState extends State<_BrainSplitFullscreenView> {
  _BimanualBrainSplitGameState get state => widget.state;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !state.mounted ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      state._visible = true;
      if (widget.autoStart || !state._running) {
        state._start();
      } else {
        state._resume(manual: true);
      }
    });
  }

  Future<void> _showStatus(AppI18n i18n) async {
    state._pause();
    await showDialog<void>(
      context: context,
      builder: (context) => _HumanDialog(
        title: Text(
          i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.bimanual_coordination_a59f9d',
          ),
        ),
        content: _BrainSplitFullscreenStatusPanel(state: state, i18n: i18n),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(
              state._running
                  ? i18n.t('resume')
                  : MaterialLocalizations.of(context).closeButtonLabel,
            ),
          ),
        ],
      ),
    );
    if (mounted) state._resume(manual: true);
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          state._visible = false;
          state._pause();
        }
      },
      child: Scaffold(
        key: const ValueKey('brain_split_fullscreen_view'),
        backgroundColor: Theme.of(context).colorScheme.surface,
        body: SafeArea(
          child: ListenableBuilder(
            listenable: state._viewSignal,
            builder: (context, _) => LayoutBuilder(
              builder: (context, constraints) {
                final compact =
                    constraints.maxWidth < 680 || constraints.maxHeight < 390;
                final dense = constraints.maxHeight < 430;
                final token = state._serial;
                final plan = state._plan;
                return Padding(
                  padding: EdgeInsets.all(dense ? 4 : 8),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          _HumanTestFullscreenIconButton(
                            key: const ValueKey(
                              'brain_split_fullscreen_close_button',
                            ),
                            onPressed: () => Navigator.of(context).pop(),
                            icon: Icons.fullscreen_exit_rounded,
                            tooltip: i18n.t(
                              'inline.plan295.life.exit_fullscreen.9afc176b038f',
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: _BrainSplitStatusButton(
                              state: state,
                              i18n: i18n,
                              onTap: () => _showStatus(i18n),
                            ),
                          ),
                          const SizedBox(width: 4),
                          _BrainSplitFullscreenSessionActions(
                            state: state,
                            i18n: i18n,
                            compact: compact,
                            onExit: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                      SizedBox(height: dense ? 4 : 8),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (plan == null)
                              _BrainSplitRoundFeedback(state: state, i18n: i18n)
                            else
                              _BrainSplitStage(
                                key: ValueKey('brain_split_stage_$token'),
                                state: state,
                                plan: plan,
                                dense: dense,
                                onLaneResult: (side, result) => state
                                    ._recordLaneResult(token, side, result),
                              ),
                            if (state._active && state._readySeconds > 0)
                              _BrainSplitReadyOverlay(
                                seconds: state._readySeconds,
                              ),
                            if (state._paused && state._interrupted)
                              ColoredBox(
                                color: Theme.of(
                                  context,
                                ).colorScheme.surface.withValues(alpha: .84),
                                child: Center(
                                  child: _HumanActionButton(
                                    key: const ValueKey(
                                      'brain_split_resume_button',
                                    ),
                                    label: i18n.t('resume'),
                                    icon: Icons.play_arrow_rounded,
                                    onPressed: () =>
                                        state._resume(manual: true),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _BrainSplitStatusButton extends StatefulWidget {
  const _BrainSplitStatusButton({
    required this.state,
    required this.i18n,
    required this.onTap,
  });
  final _BimanualBrainSplitGameState state;
  final AppI18n i18n;
  final VoidCallback onTap;

  @override
  State<_BrainSplitStatusButton> createState() =>
      _BrainSplitStatusButtonState();
}

class _BrainSplitStatusButtonState extends State<_BrainSplitStatusButton> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _syncTimer();
  }

  @override
  void didUpdateWidget(covariant _BrainSplitStatusButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTimer();
  }

  void _syncTimer() {
    if (!widget.state._playing || widget.state._plan == null) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final plan = state._plan;
    final limit = plan?.durationMs ?? 0;
    final ms = math.max(0, limit - state._roundStopwatch.elapsedMilliseconds);
    final progress = state._progressLabel(widget.i18n);
    final remaining = '${(ms / 1000).ceil()} s';
    final label = state._running
        ? widget.i18n.t('inline.plan294.breathing.pause_b6fe36b8')
        : widget.i18n.t('progress');
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: label,
      child: _HumanTestFullscreenPanel(
        key: const ValueKey('brain_split_fullscreen_status_peek'),
        shadowOpacity: 0.06,
        padding: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: widget.onTap,
          child: SizedBox(
            height: 48,
            child: LayoutBuilder(
              builder: (context, bounds) {
                final narrow = bounds.maxWidth < 125;
                final summary = bounds.maxWidth > 210
                    ? '$progress  ·  ${state._score}  ·  $remaining'
                    : '$progress  ·  $remaining';
                return Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: narrow ? 3 : 12,
                    vertical: 4,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            if (bounds.maxWidth >= 77)
                              Icon(
                                state._playing
                                    ? Icons.pause_rounded
                                    : Icons.info_outline,
                                size: 20,
                              ),
                            Expanded(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  plan == null || narrow ? progress : summary,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (plan != null)
                        LinearProgressIndicator(
                          value: ms / math.max(1, limit),
                          borderRadius: BorderRadius.circular(4),
                          color: ms < 3000 ? scheme.error : scheme.primary,
                          semanticsLabel:
                              '${widget.i18n.t('toolbox.miniGames.match3.report.remaining_time')} $remaining',
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _BrainSplitFullscreenStatusPanel extends StatelessWidget {
  const _BrainSplitFullscreenStatusPanel({
    required this.state,
    required this.i18n,
  });

  final _BimanualBrainSplitGameState state;
  final AppI18n i18n;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 540),
      child: _HumanTestFullscreenPanel(
        key: const ValueKey<String>('brain_split_fullscreen_status_panel'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            _HumanTestFullscreenMetric(
              label: i18n.t('toolbox.sound.piano.mode'),
              value: state._modeLabel(i18n),
              accent: _BimanualBrainSplitGameState._accent,
            ),
            _HumanTestFullscreenMetric(
              label: i18n.t('progress'),
              value: state._progressLabel(i18n),
              accent: _BimanualBrainSplitGameState._traceAccent,
            ),
            _HumanTestFullscreenMetric(
              label: i18n.t('inline.plan295.life.score.e58eff17f23d'),
              value: '${state._score}',
              accent: _BimanualBrainSplitGameState._rightAccent,
            ),
            _HumanTestFullscreenMetric(
              label: i18n.t(
                'inline.ui.pages.toolbox_human_tests_action.combo_e9df71',
              ),
              value: '${state._combo}',
              accent: _BimanualBrainSplitGameState._climbAccent,
            ),
            if (state._timeLimitMs > 0)
              _HumanTestFullscreenMetric(
                label: i18n.t('toolbox.miniGames.match3.report.remaining_time'),
                value: _formatSeconds(
                  math.max(
                        0,
                        state._timeLimitMs -
                            state._sessionStopwatch.elapsedMilliseconds,
                      ) /
                      1000,
                ),
                accent: _BimanualBrainSplitGameState._traceAccent,
              ),
            _HumanTestFullscreenMetric(
              label: i18n.t(
                'inline.ui.pages.practice_review_page.accuracy_8cf5a1',
              ),
              value: state._records.isEmpty
                  ? '-'
                  : '${(state._accuracy * 100).round()}%',
              accent: _BimanualBrainSplitGameState._dangerAccent,
            ),
          ],
        ),
      ),
    );
  }
}

class _BrainSplitFullscreenSessionActions extends StatelessWidget {
  const _BrainSplitFullscreenSessionActions({
    required this.state,
    required this.i18n,
    required this.compact,
    required this.onExit,
  });

  final _BimanualBrainSplitGameState state;
  final AppI18n i18n;
  final bool compact;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final reportEnabled = state._records.isNotEmpty;
    final width =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal;
    return _HumanTestFullscreenPanel(
      shadowOpacity: 0.06,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 2 : 4,
        vertical: compact ? 2 : 4,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          IconButton(
            key: const ValueKey<String>('brain_split_fullscreen_start_button'),
            tooltip: state._running
                ? i18n.t('inline.ui.pages.practice_session_page.finish_10bd36')
                : i18n.t('toolbox.breathing.start'),
            onPressed: state._running ? state._stopChallenge : state._start,
            icon: Icon(
              state._running ? Icons.stop_rounded : Icons.play_arrow_rounded,
            ),
          ),
          if (width >= 350)
            IconButton(
              key: const ValueKey<String>(
                'brain_split_fullscreen_reset_button',
              ),
              tooltip: i18n.t('appearanceReset'),
              onPressed: () {
                state._start();
              },
              icon: const Icon(Icons.restart_alt_rounded),
            ),
          IconButton(
            key: const ValueKey<String>(
              'brain_split_fullscreen_settings_button',
            ),
            tooltip: i18n.t('settings'),
            onPressed: () => state._showSettingsDialog(context),
            icon: const Icon(Icons.tune_rounded),
          ),
          if (!compact)
            IconButton(
              key: const ValueKey<String>(
                'brain_split_fullscreen_report_button',
              ),
              tooltip: i18n.t('toolbox.sleep.assist.reportCard'),
              onPressed: reportEnabled
                  ? () => state._showReport(context)
                  : null,
              icon: const Icon(Icons.assessment_rounded),
            ),
          _BrainSplitActionMenuButton(
            state: state,
            i18n: i18n,
            fullscreen: true,
            onExit: onExit,
          ),
        ],
      ),
    );
  }
}

class _BrainSplitRoundFeedback extends StatelessWidget {
  const _BrainSplitRoundFeedback({required this.state, required this.i18n});
  final _BimanualBrainSplitGameState state;
  final AppI18n i18n;

  @override
  Widget build(BuildContext context) {
    final record = state._records.lastOrNull;
    if (record == null) {
      return Center(
        child: _HumanActionButton(
          label: i18n.t('toolbox.breathing.start'),
          icon: Icons.play_arrow_rounded,
          onPressed: state._start,
        ),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: _HumanPanel(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (state._done)
                  _HumanActionButton(
                    label: i18n.t('toolbox.sleep.assist.reportCard'),
                    icon: Icons.assessment_outlined,
                    onPressed: () => state._showReport(context),
                  ),
                const SizedBox(height: 8),
                _BrainSplitRoundLine(
                  record: record,
                  i18n: i18n,
                  index: state._records.length,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BrainSplitReadyOverlay extends StatelessWidget {
  const _BrainSplitReadyOverlay({required this.seconds});
  final int seconds;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = AppI18n(
      Localizations.localeOf(context).languageCode,
    ).t('toolbox.sound.focus.stageSummaryIdle');
    return AbsorbPointer(
      key: const ValueKey('brain_split_countdown'),
      child: ColoredBox(
        color: colors.surface.withValues(alpha: .24),
        child: Center(
          child: Semantics(
            liveRegion: true,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Material(
                color: colors.inverseSurface,
                borderRadius: BorderRadius.circular(24),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 12,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.onInverseSurface,
                        ),
                      ),
                      Text(
                        seconds.toString(),
                        style: theme.textTheme.displayMedium?.copyWith(
                          color: colors.onInverseSurface,
                          fontWeight: FontWeight.w800,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

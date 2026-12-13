part of 'toolbox_human_tests.dart';

class _BalanceTopBar extends StatelessWidget {
  const _BalanceTopBar({
    required this.title,
    required this.sensorLabel,
    required this.onSettings,
  });

  final String title;
  final String sensorLabel;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final theme = Theme.of(context).textTheme;
    return Row(
      children: [
        const BackButton(color: Colors.white),
        const SizedBox(width: 4),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.titleMedium?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                sensorLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.labelMedium?.copyWith(
                  color: _BalanceTestPageState._accent,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: i18n.t('settings'),
          onPressed: onSettings,
          icon: const Icon(Icons.tune_rounded),
          color: Colors.white,
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
        ),
      ],
    );
  }
}

class _BalanceControls extends StatelessWidget {
  const _BalanceControls({
    required this.i18n,
    required this.status,
    required this.running,
    required this.paused,
    required this.hasResult,
    required this.onToggle,
    required this.onReset,
    required this.onReport,
    required this.indicators,
  });

  final AppI18n i18n;
  final String status;
  final bool running;
  final bool paused;
  final bool hasResult;
  final VoidCallback onToggle;
  final VoidCallback onReset;
  final VoidCallback onReport;
  final Widget indicators;

  @override
  Widget build(BuildContext context) {
    final label = paused
        ? i18n.t('resume')
        : running
        ? i18n.t('inline.plan294.breathing.pause_b6fe36b8')
        : hasResult
        ? i18n.t('toolbox.human.balance.action.restart')
        : i18n.t('toolbox.human.balance.action.start');
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .065),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: .12)),
      ),
      padding: const EdgeInsets.all(10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              primary: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    status,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 8),
                  indicators,
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  key: const ValueKey('balance_primary'),
                  onPressed: onToggle,
                  style: FilledButton.styleFrom(
                    backgroundColor: _BalanceTestPageState._accent,
                    foregroundColor: _BalanceTestPageState._background,
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    textStyle: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  child: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: i18n.t('toolbox.breathing.reset'),
                onPressed: running || hasResult ? onReset : null,
                icon: const Icon(Icons.refresh_rounded),
                color: Colors.white,
                disabledColor: Colors.white38,
                constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
              ),
              IconButton(
                key: const ValueKey('balance_report'),
                tooltip: i18n.t('toolbox.human.balance.action.report'),
                onPressed: running || hasResult ? onReport : null,
                icon: const Icon(Icons.insights_rounded),
                color: Colors.white,
                disabledColor: Colors.white38,
                constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BalanceIndicators extends StatelessWidget {
  const _BalanceIndicators({
    required this.i18n,
    required this.state,
    required this.goal,
    required this.manual,
    required this.enabled,
    required this.tilt,
    required this.onTiltX,
    required this.onTiltY,
  });

  final AppI18n i18n;
  final ToolboxHumanBalanceState state;
  final int? goal;
  final bool manual;
  final bool enabled;
  final ToolboxHumanBalanceTilt tilt;
  final ValueChanged<double> onTiltX;
  final ValueChanged<double> onTiltY;

  @override
  Widget build(BuildContext context) {
    final target = state.elapsedSeconds > 0 ? state.targetSeconds : goal;
    final label = Theme.of(context).textTheme.labelLarge?.copyWith(
      color: Colors.white,
      fontWeight: FontWeight.w800,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    Widget reading(IconData icon, String title, String value, {int flex = 1}) {
      return Expanded(
        flex: flex,
        child: Tooltip(
          message: title,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              children: [
                Icon(icon, color: _BalanceTestPageState._accent, size: 18),
                const SizedBox(width: 5),
                Text(value, style: label),
              ],
            ),
          ),
        ),
      );
    }

    Widget axis(
      String label,
      IconData icon,
      double value,
      ValueChanged<double> change,
    ) {
      const limit = ToolboxHumanBalanceController.maxTiltDegrees;
      return Expanded(
        child: Row(
          children: [
            Tooltip(
              message: label,
              child: Icon(icon, color: Colors.white70, size: 18),
            ),
            Expanded(
              child: Slider(
                min: -limit,
                max: limit,
                value: value.clamp(-limit, limit).toDouble(),
                activeColor: _BalanceTestPageState._accent,
                inactiveColor: Colors.white24,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                semanticFormatterCallback: (value) =>
                    '$label ${_formatDegrees(value)}',
                onChanged: enabled ? change : null,
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            reading(
              Icons.timer_outlined,
              i18n.t('toolbox.human.balance.metric.time'),
              target == null
                  ? _formatSeconds(state.elapsedSeconds)
                  : i18n.t(
                      'toolbox.human.balance.metric.progress',
                      params: {
                        'elapsed': state.elapsedSeconds.toStringAsFixed(1),
                        'goal': target,
                      },
                    ),
              flex: 2,
            ),
            reading(
              Icons.center_focus_strong_rounded,
              i18n.t('toolbox.human.balance.metric.current_offset'),
              _formatPercent(state.currentOffsetPercent),
            ),
            reading(
              Icons.screen_rotation_alt_rounded,
              i18n.t('toolbox.human.balance.metric.tilt'),
              _formatDegrees(
                tilt.magnitudeDegrees.clamp(
                  0,
                  ToolboxHumanBalanceController.maxTiltDegrees,
                ),
              ),
            ),
          ],
        ),
        if (target != null) ...[
          const SizedBox(height: 7),
          LinearProgressIndicator(
            value: (state.elapsedSeconds / target).clamp(0.0, 1.0),
            color: _BalanceTestPageState._accent,
            backgroundColor: Colors.white12,
            borderRadius: BorderRadius.circular(99),
          ),
        ],
        if (manual)
          SizedBox(
            height: 48,
            child: Row(
              children: [
                axis(
                  i18n.t('toolbox.human.balance.manual.roll'),
                  Icons.swap_horiz_rounded,
                  tilt.xDegrees,
                  onTiltX,
                ),
                const SizedBox(width: 8),
                axis(
                  i18n.t('toolbox.human.balance.manual.pitch'),
                  Icons.swap_vert_rounded,
                  tilt.yDegrees,
                  onTiltY,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _BalanceOptions extends StatelessWidget {
  const _BalanceOptions({
    required this.available,
    required this.manual,
    required this.running,
    required this.goal,
    required this.onManual,
    required this.onGoal,
  });

  final bool available;
  final bool manual;
  final bool running;
  final int? goal;
  final ValueChanged<bool> onManual;
  final ValueChanged<int?> onGoal;

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final theme = Theme.of(context).textTheme;
    return _HumanDialog(
      title: Text(i18n.t('settings')),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            i18n.t('toolbox.human.balance.options.goal'),
            style: theme.titleSmall,
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final seconds in const <int?>[15, 30, 60, null])
                ChoiceChip(
                  key: ValueKey('balance_goal_$seconds'),
                  selected: seconds == goal,
                  showCheckmark: true,
                  label: Text(
                    seconds == null
                        ? i18n.t('toolbox.human.balance.options.free')
                        : i18n.t(
                            'toolbox.human.balance.options.seconds',
                            params: {'seconds': seconds},
                          ),
                  ),
                  onSelected: running ? null : (_) => onGoal(seconds),
                ),
            ],
          ),
          if (running)
            Text(
              i18n.t('toolbox.human.balance.options.locked'),
              style: theme.bodySmall,
            ),
          const SizedBox(height: 8),
          Text(
            goal == null
                ? i18n.t('toolbox.human.balance.options.free_hint')
                : i18n.t('toolbox.human.balance.subtitle'),
          ),
          const Divider(height: 24),
          if (available)
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ChoiceChip(
                  selected: !manual,
                  showCheckmark: true,
                  label: Text(i18n.t('toolbox.human.balance.sensor.active')),
                  onSelected: (_) => onManual(false),
                ),
                ChoiceChip(
                  selected: manual,
                  showCheckmark: true,
                  label: Text(i18n.t('toolbox.human.balance.sensor.manual')),
                  onSelected: (_) => onManual(true),
                ),
              ],
            )
          else
            Text(
              i18n.t('toolbox.human.balance.sensor.fallback_body'),
              style: theme.titleSmall,
            ),
          const SizedBox(height: 8),
          Text(
            manual
                ? i18n.t('toolbox.human.balance.options.drag')
                : i18n.t('toolbox.human.balance.options.sensor'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(i18n.t('close')),
        ),
      ],
    );
  }
}

class _BalanceReport extends StatelessWidget {
  const _BalanceReport({required this.state});

  final ToolboxHumanBalanceState state;

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final theme = Theme.of(context);
    final results = [
      (
        i18n.t('toolbox.human.balance.metric.time'),
        _formatSeconds(state.elapsedSeconds),
      ),
      (
        i18n.t('toolbox.human.balance.metric.center'),
        _formatPercent(state.centerPercent),
      ),
      (
        i18n.t('toolbox.human.balance.metric.mean'),
        _formatPercent(state.meanOffsetPercent),
      ),
      (
        i18n.t('toolbox.human.balance.metric.max_offset'),
        _formatPercent(state.maxOffsetPercent),
      ),
      (
        i18n.t('toolbox.human.balance.metric.max_tilt'),
        _formatDegrees(state.maxTiltMagnitude),
      ),
      (
        i18n.t('toolbox.human.balance.metric.impulse'),
        state.initialImpulse.toStringAsFixed(2),
      ),
    ];
    final target = state.targetSeconds;
    final message = state.running
        ? i18n.t('practice.recovery.paused')
        : state.fallen
        ? i18n.t('toolbox.human.balance.state.fallen')
        : i18n.t('toolbox.human.balance.state.won');

    return _HumanDialog(
      title: Text(i18n.t('toolbox.human.balance.report.title')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(message, style: theme.textTheme.titleMedium),
              _HumanPill(
                text: target == null
                    ? i18n.t('toolbox.human.balance.options.free')
                    : i18n.t(
                        'toolbox.human.balance.options.seconds',
                        params: {'seconds': target},
                      ),
                accent: theme.colorScheme.primary,
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (final result in results)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Expanded(flex: 3, child: Text(result.$1)),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: Text(
                      result.$2,
                      textAlign: TextAlign.end,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const Divider(height: 20),
          Text(
            state.meanOffsetPercent >= 40 || state.fallen
                ? i18n.t('toolbox.human.balance.report.body')
                : i18n.t('toolbox.human.balance.report.steady'),
          ),
          const SizedBox(height: 6),
          Text(
            i18n.t('toolbox.human.balance.report.offset'),
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(i18n.t('close')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(
            state.running
                ? i18n.t('resume')
                : i18n.t('toolbox.human.balance.action.restart'),
          ),
        ),
      ],
    );
  }
}

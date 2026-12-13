part of 'toolbox_human_tests.dart';

extension _BrainSplitSettings on _BimanualBrainSplitGameState {
  Widget _buildSettings(
    BuildContext context,
    AppI18n i18n, {
    VoidCallback? onChanged,
  }) {
    final theme = Theme.of(context);
    void applySetting(VoidCallback update) {
      _updateView(() {
        update();
        _settingsChanged = _running;
      });
      onChanged?.call();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.free_hand_pairing_7e761e',
          ),
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        _BrainSplitTaskPicker(
          title: i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.left_hand_34e2e2',
          ),
          value: _leftTaskType,
          enabled: true,
          i18n: i18n,
          labelFor: _taskLabel,
          onChanged: (type) => applySetting(() => _leftTaskType = type),
        ),
        const SizedBox(height: 12),
        _BrainSplitTaskPicker(
          title: i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.right_hand_b18dc8',
          ),
          value: _rightTaskType,
          enabled: true,
          i18n: i18n,
          labelFor: _taskLabel,
          onChanged: (type) => applySetting(() => _rightTaskType = type),
        ),
        const SizedBox(height: 12),
        Text(
          i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.difficulty_0f6c2f',
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _BimanualDifficulty.values
              .map(
                (difficulty) => ChoiceChip(
                  label: Text(_difficultyLabel(i18n, difficulty)),
                  selected: _difficulty == difficulty,
                  onSelected: (_) =>
                      applySetting(() => _applyDifficultyPreset(difficulty)),
                ),
              )
              .toList(growable: false),
        ),
        const SizedBox(height: 12),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _infiniteMode,
          onChanged: (value) =>
              applySetting(() => _infiniteMode = value ?? false),
          title: Text(
            i18n.t(
              'inline.ui.pages.toolbox_human_tests_bimanual.endless_mode_d6f516',
            ),
          ),
          subtitle: Text(
            i18n.t(
              'inline.ui.pages.toolbox_human_tests_bimanual.success_keeps_scoring_failure_restarts_the_stream_stop_m_c37baf',
            ),
          ),
          controlAffinity: ListTileControlAffinity.leading,
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _singleSidePractice,
          onChanged: (value) =>
              applySetting(() => _singleSidePractice = value ?? false),
          title: Text(
            i18n.t(
              'inline.ui.pages.toolbox_human_tests_bimanual.single_side_practice_5eb870',
            ),
          ),
          subtitle: Text(
            i18n.t(
              'inline.ui.pages.toolbox_human_tests_bimanual.off_by_default_train_one_selected_side_while_the_other_r_5bf776',
            ),
          ),
          controlAffinity: ListTileControlAffinity.leading,
        ),
        if (_singleSidePractice)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  i18n.t(
                    'inline.ui.pages.toolbox_human_tests_bimanual.practice_side_941976',
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _BimanualSide.values
                      .map(
                        (side) => ChoiceChip(
                          label: Text(
                            side == _BimanualSide.left
                                ? i18n.t(
                                    'inline.ui.pages.toolbox_human_tests_bimanual.left_only_4535e8',
                                  )
                                : i18n.t(
                                    'inline.ui.pages.toolbox_human_tests_bimanual.right_only_5749cd',
                                  ),
                          ),
                          selected: _practiceSide == side,
                          onSelected: (_) =>
                              applySetting(() => _practiceSide = side),
                        ),
                      )
                      .toList(growable: false),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        _taskSection(
          type: _BimanualTaskType.trace,
          initiallyExpanded:
              _leftTaskType == _BimanualTaskType.trace ||
              _rightTaskType == _BimanualTaskType.trace,
          title: i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.trace_settings_c4ac2e',
          ),
          subtitle: i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.each_round_generates_seeded_geometric_one_stroke_nodes_s_91a018',
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.pattern_mode_d49ce9',
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _BrainSplitTracePattern.values
                    .map(
                      (pattern) => ChoiceChip(
                        key: ValueKey<String>(
                          'brain_split_trace_pattern_${pattern.name}',
                        ),
                        label: Text(_tracePatternLabel(i18n, pattern)),
                        selected: _tracePattern == pattern,
                        onSelected: (_) =>
                            applySetting(() => _tracePattern = pattern),
                      ),
                    )
                    .toList(growable: false),
              ),
              const SizedBox(height: 12),
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.line_style_b76ab3',
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _BrainSplitTraceLineStyle.values
                    .map(
                      (style) => ChoiceChip(
                        label: Text(_traceLineStyleLabel(i18n, style)),
                        selected: _traceLineStyle == style,
                        onSelected: (_) =>
                            applySetting(() => _traceLineStyle = style),
                      ),
                    )
                    .toList(growable: false),
              ),
              const SizedBox(height: 12),
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.segment_geometry_39fa24',
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _BrainSplitTraceSegmentMode.values
                    .map(
                      (mode) => ChoiceChip(
                        label: Text(_traceSegmentModeLabel(i18n, mode)),
                        selected: _traceSegmentMode == mode,
                        onSelected: (_) =>
                            applySetting(() => _traceSegmentMode = mode),
                      ),
                    )
                    .toList(growable: false),
              ),
              const SizedBox(height: 12),
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.checkpoints_1727ee',
                ),
              ),
              _BrainSplitSlider(
                value: _traceNodeCount.toDouble(),
                min: 4,
                max: 12,
                divisions: 8,
                label: '$_traceNodeCount',
                onChanged: (value) =>
                    applySetting(() => _traceNodeCount = value.round()),
              ),
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.minimum_angle_a8819f',
                ),
              ),
              _BrainSplitSlider(
                value: _traceMinAngleDegrees,
                min: 15,
                max: 70,
                divisions: 11,
                label: '${_traceMinAngleDegrees.round()}°',
                onChanged: (value) =>
                    applySetting(() => _traceMinAngleDegrees = value),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _traceColorSegments,
                onChanged: (value) =>
                    applySetting(() => _traceColorSegments = value ?? false),
                title: Text(
                  i18n.t(
                    'inline.ui.pages.toolbox_human_tests_bimanual.color_each_segment_8b8a8f',
                  ),
                ),
                subtitle: Text(
                  i18n.t(
                    'inline.ui.pages.toolbox_human_tests_bimanual.use_colors_and_arrows_to_clarify_the_next_segment_in_com_32efb2',
                  ),
                ),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _taskSection(
          type: _BimanualTaskType.bounce,
          initiallyExpanded:
              _leftTaskType == _BimanualTaskType.bounce ||
              _rightTaskType == _BimanualTaskType.bounce,
          title: i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.bounce_settings_6089d7',
          ),
          subtitle: i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.the_smaller_ball_now_hits_random_bumpers_the_paddle_sits_f92c94',
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.ball_speed_a2718f',
                ),
              ),
              _BrainSplitSlider(
                value: _bounceSpeedScale,
                min: 0.7,
                max: 1.7,
                divisions: 10,
                label: '${_bounceSpeedScale.toStringAsFixed(2)}×',
                onChanged: (value) =>
                    applySetting(() => _bounceSpeedScale = value),
              ),
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.ball_size_c0183a',
                ),
              ),
              _BrainSplitSlider(
                value: _bounceBallRadius,
                min: 0.030,
                max: 0.060,
                divisions: 15,
                label: '${(_bounceBallRadius * 100).toStringAsFixed(1)}%',
                onChanged: (value) =>
                    applySetting(() => _bounceBallRadius = value),
              ),
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.ball_count_6464c6',
                ),
              ),
              _BrainSplitSlider(
                value: _bounceBallCount.toDouble(),
                min: 1,
                max: 3,
                divisions: 2,
                label: '$_bounceBallCount',
                onChanged: (value) =>
                    applySetting(() => _bounceBallCount = value.round()),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _bounceCollisionAcceleration,
                onChanged: (value) => applySetting(
                  () => _bounceCollisionAcceleration = value ?? false,
                ),
                title: Text(
                  i18n.t(
                    'inline.ui.pages.toolbox_human_tests_bimanual.collision_boost_0bec36',
                  ),
                ),
                subtitle: Text(
                  i18n.t(
                    'inline.ui.pages.toolbox_human_tests_bimanual.off_means_rebound_only_on_makes_paddle_and_bumper_hits_g_9fc83d',
                  ),
                ),
                controlAffinity: ListTileControlAffinity.leading,
              ),
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.rally_target_239f76',
                ),
              ),
              _BrainSplitSlider(
                value: _bounceTargetRallies.toDouble(),
                min: 3,
                max: 10,
                divisions: 7,
                label: '$_bounceTargetRallies',
                onChanged: (value) =>
                    applySetting(() => _bounceTargetRallies = value.round()),
              ),
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.paddle_width_428df9',
                ),
              ),
              _BrainSplitSlider(
                value: _bouncePaddleWidth,
                min: 0.18,
                max: 0.34,
                divisions: 8,
                label: '${(_bouncePaddleWidth * 100).round()}%',
                onChanged: (value) =>
                    applySetting(() => _bouncePaddleWidth = value),
              ),
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.paddle_thickness_139446',
                ),
              ),
              _BrainSplitSlider(
                value: _bouncePaddleHeight,
                min: 0.026,
                max: 0.07,
                divisions: 11,
                label: '${(_bouncePaddleHeight * 100).toStringAsFixed(1)}%',
                onChanged: (value) =>
                    applySetting(() => _bouncePaddleHeight = value),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _taskSection(
          type: _BimanualTaskType.climb,
          initiallyExpanded:
              _leftTaskType == _BimanualTaskType.climb ||
              _rightTaskType == _BimanualTaskType.climb,
          title: i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.high_jump_settings_976df2',
          ),
          subtitle: i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.high_jump_now_uses_horizontally_moving_platforms_tap_or_54e660',
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.platform_levels_1a3038',
                ),
              ),
              _BrainSplitSlider(
                value: _climbStepCount.toDouble(),
                min: 5,
                max: 11,
                divisions: 6,
                label: '$_climbStepCount',
                onChanged: (value) =>
                    applySetting(() => _climbStepCount = value.round()),
              ),
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.platform_width_75703e',
                ),
              ),
              _BrainSplitSlider(
                value: _climbPlatformWidth,
                min: 0.18,
                max: 0.44,
                divisions: 13,
                label: '${(_climbPlatformWidth * 100).round()}%',
                onChanged: (value) =>
                    applySetting(() => _climbPlatformWidth = value),
              ),
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.width_randomness_974a66',
                ),
              ),
              _BrainSplitSlider(
                value: _climbPlatformWidthRandomness,
                min: 0,
                max: 0.16,
                divisions: 8,
                label: _climbPlatformWidthRandomness == 0
                    ? i18n.t(
                        'inline.ui.pages.toolbox_human_tests_bimanual.fixed_d6d145',
                      )
                    : '±${(_climbPlatformWidthRandomness * 100).round()}%',
                onChanged: (value) =>
                    applySetting(() => _climbPlatformWidthRandomness = value),
              ),
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.platform_speed_fc47e9',
                ),
              ),
              _BrainSplitSlider(
                value: _climbPlatformSpeedLevel.toDouble(),
                min: 1,
                max: 4,
                divisions: 3,
                label: '$_climbPlatformSpeedLevel',
                onChanged: (value) => applySetting(
                  () => _climbPlatformSpeedLevel = value.round(),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(i18n.t('inline.plan294.breathing.rounds_06b0afec')),
        _BrainSplitSlider(
          value: _roundCount.toDouble(),
          min: 1,
          max: 30,
          divisions: 29,
          label: '$_roundCount',
          onChanged: _infiniteMode
              ? null
              : (value) => applySetting(() => _roundCount = value.round()),
        ),
        const SizedBox(height: 12),
        Text(
          i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.time_limit_441287',
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _BimanualBrainSplitGameState._timeLimitPresetsMs
              .map(
                (limitMs) => ChoiceChip(
                  label: Text(_timeLimitLabel(i18n, limitMs)),
                  selected: _timeLimitMs == limitMs,
                  onSelected: (_) => applySetting(() => _timeLimitMs = limitMs),
                ),
              )
              .toList(growable: false),
        ),
        Text(
          i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.pace_level_029663',
          ),
        ),
        _BrainSplitSlider(
          value: _paceLevel.toDouble(),
          min: 1,
          max: 4,
          divisions: 3,
          label: '$_paceLevel',
          onChanged: (value) => applySetting(() => _paceLevel = value.round()),
        ),
        Text(
          i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.sync_window_d62f6b',
          ),
        ),
        _BrainSplitSlider(
          value: _syncWindowMs.toDouble(),
          min: 120,
          max: 520,
          divisions: 10,
          label: '$_syncWindowMs ms',
          onChanged: (value) =>
              applySetting(() => _syncWindowMs = value.round()),
        ),
        Text(
          i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.charge_window_e9bbc1',
          ),
        ),
        _BrainSplitSlider(
          value: _holdTargetMs.toDouble(),
          min: 220,
          max: 720,
          divisions: 10,
          label: '$_holdTargetMs ms',
          onChanged: (value) =>
              applySetting(() => _holdTargetMs = value.round()),
        ),
      ],
    );
  }

  Widget _taskSection({
    required _BimanualTaskType type,
    required String title,
    required String subtitle,
    required bool initiallyExpanded,
    required Widget child,
  }) {
    return KeyedSubtree(
      key: ValueKey((type, initiallyExpanded)),
      child: _HumanSettingsSection(
        title: title,
        subtitle: subtitle,
        initiallyExpanded: initiallyExpanded,
        child: child,
      ),
    );
  }
}

class _BrainSplitTaskPicker extends StatelessWidget {
  const _BrainSplitTaskPicker({
    required this.title,
    required this.value,
    required this.enabled,
    required this.i18n,
    required this.labelFor,
    required this.onChanged,
  });

  final String title;
  final _BimanualTaskType value;
  final bool enabled;
  final AppI18n i18n;
  final String Function(AppI18n i18n, _BimanualTaskType type) labelFor;
  final ValueChanged<_BimanualTaskType> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          title,
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _BimanualTaskType.values
              .map(
                (type) => ChoiceChip(
                  label: Text(labelFor(i18n, type)),
                  selected: value == type,
                  onSelected: enabled ? (_) => onChanged(type) : null,
                ),
              )
              .toList(growable: false),
        ),
      ],
    );
  }
}

class _BrainSplitFullscreenSettingsDialog extends StatelessWidget {
  const _BrainSplitFullscreenSettingsDialog({required this.state});

  final _BimanualBrainSplitGameState state;

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    return _HumanDialog(
      key: const ValueKey('brain_split_fullscreen_settings_dialog'),
      title: Text(
        i18n.t(
          'inline.ui.pages.toolbox_human_tests_bimanual.bimanual_settings_573e63',
        ),
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            i18n.t(
              'inline.ui.pages.toolbox_human_tests_bimanual.split_brain_settings_d28311',
            ),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (state._running)
            Text(
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_bimanual.running_sessions_lock_settings_reset_to_restart_with_new_e4ef6f',
              ),
            ),
          const SizedBox(height: 8),
          StatefulBuilder(
            builder: (context, setDialogState) => state._buildSettings(
              context,
              i18n,
              onChanged: () => setDialogState(() {}),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).closeButtonLabel),
        ),
      ],
    );
  }
}

class _BrainSplitSlider extends StatelessWidget {
  const _BrainSplitSlider({
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.label,
    required this.onChanged,
  });

  final double value;
  final double min;
  final double max;
  final int divisions;
  final String label;
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            label: label,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 72,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(label, style: Theme.of(context).textTheme.labelLarge),
          ),
        ),
      ],
    );
  }
}

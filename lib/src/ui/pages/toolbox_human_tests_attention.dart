part of 'toolbox_human_tests.dart';

class SustainedAttentionTestPage extends StatefulWidget {
  const SustainedAttentionTestPage({super.key});

  @override
  State<SustainedAttentionTestPage> createState() =>
      _SustainedAttentionTestPageState();
}

enum _AttentionMode { goNoGo, oddball, nBack }

enum _AttentionPace { calm, standard, fast }

class _AttentionRecord {
  const _AttentionRecord({
    required this.index,
    required this.symbol,
    required this.target,
    required this.tapped,
    required this.reactionMs,
  });

  final int index;
  final String symbol;
  final bool target;
  final bool tapped;
  final int? reactionMs;
}

class _SustainedAttentionTestPageState
    extends State<SustainedAttentionTestPage> {
  late _AttentionMode _roundMode;
  late _AttentionPace _roundPace;
  late int _roundCount;
  final math.Random _random = math.Random();
  Timer? _timer;
  _AttentionMode _mode = _AttentionMode.goNoGo;
  _AttentionPace _pace = _AttentionPace.standard;
  int _stimulusCount = 40;
  int _targetProbability = 24;
  int _nBack = 1;
  int _step = 0;
  int _hits = 0;
  int _misses = 0;
  int _falseAlarms = 0;
  int _correctRejects = 0;
  int _tapFeedbackSerial = 0;
  String _current = '-';
  bool _running = false;
  bool _target = false;
  bool _tappedThisStimulus = false;
  bool _highlightTargets = false;
  bool? _tapFeedbackCorrect;
  DateTime? _stimulusStartedAt;
  final List<String> _sequence = <String>[];
  final List<_AttentionRecord> _records = <_AttentionRecord>[];
  bool _reportDialogOpen = false;

  int get _paceMs => switch (_pace) {
    _AttentionPace.calm => 1100,
    _AttentionPace.standard => 820,
    _AttentionPace.fast => 620,
  };

  int _hitTotalMs = 0;
  int get _averageReactionMs => _hits == 0 ? 0 : (_hitTotalMs / _hits).round();

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _start() {
    _timer?.cancel();
    setState(() {
      _step = 0;
      _hits = 0;
      _hitTotalMs = 0;
      _misses = 0;
      _falseAlarms = 0;
      _correctRejects = 0;
      _running = true;
      _roundMode = _mode;
      _roundPace = _pace;
      _roundCount = _stimulusCount;
      _current = '-';
      _target = false;
      _tappedThisStimulus = false;
      _tapFeedbackSerial = 0;
      _tapFeedbackCorrect = null;
      _stimulusStartedAt = null;
      _sequence.clear();
      _records.clear();
    });
    _advance();
    _timer = Timer.periodic(Duration(milliseconds: _paceMs), (_) => _advance());
  }

  void _stop() {
    _timer?.cancel();
    _finalizeCurrentStimulus();
    setState(() => _running = false);
    unawaited(_showReport());
  }

  void _reset() {
    _timer?.cancel();
    setState(() {
      _step = 0;
      _hits = 0;
      _hitTotalMs = 0;
      _misses = 0;
      _falseAlarms = 0;
      _correctRejects = 0;
      _running = false;
      _current = '-';
      _target = false;
      _tappedThisStimulus = false;
      _tapFeedbackSerial = 0;
      _tapFeedbackCorrect = null;
      _stimulusStartedAt = null;
      _sequence.clear();
      _records.clear();
    });
  }

  void _advance() {
    if (!mounted || !_running) {
      return;
    }
    _finalizeCurrentStimulus();
    if (_step >= _stimulusCount) {
      _stop();
      return;
    }
    final next = _nextStimulus();
    setState(() {
      _step += 1;
      _current = next.$1;
      _target = next.$2;
      _sequence.add(_current);
      _tappedThisStimulus = false;
      _tapFeedbackCorrect = null;
      _stimulusStartedAt = DateTime.now();
    });
  }

  (String, bool) _nextStimulus() {
    final letters = switch (_mode) {
      _AttentionMode.goNoGo => <String>['A', 'H', 'K', 'M', 'N', 'S', 'T', 'Y'],
      _AttentionMode.oddball => <String>['O', 'Q', 'C', 'G', 'D', 'U'],
      _AttentionMode.nBack => <String>['A', 'B', 'C', 'D', 'E', 'F'],
    };
    if (_mode == _AttentionMode.nBack) {
      // A warm-up letter has no predecessor and cannot be a match.
      if (_sequence.length < _nBack) return (_sample(_random, letters), false);
      final previous = _sequence[_sequence.length - _nBack];
      if (_random.nextInt(100) < _targetProbability) return (previous, true);
      return (
        _sample(
          _random,
          letters.where((letter) => letter != previous).toList(),
        ),
        false,
      );
    }
    final target = _random.nextInt(100) < _targetProbability;
    return (target ? 'X' : _sample(_random, letters), target);
  }

  void _finalizeCurrentStimulus() {
    if (_step <= 0 || _current == '-') {
      return;
    }
    if (_target && !_tappedThisStimulus) {
      _misses += 1;
    } else if (!_target && !_tappedThisStimulus) {
      _correctRejects += 1;
    }
    _records.add(
      _AttentionRecord(
        index: _step,
        symbol: _current,
        target: _target,
        tapped: _tappedThisStimulus,
        reactionMs: null,
      ),
    );
    _current = '-';
  }

  void _tap() {
    if (!_running) {
      return;
    }
    if (_tappedThisStimulus) {
      _showTapFeedback(correct: null);
      return;
    }
    final started = _stimulusStartedAt ?? DateTime.now();
    final reactionMs = DateTime.now().difference(started).inMilliseconds;
    final correctTap = _target;
    setState(() {
      if (_target && !_tappedThisStimulus) {
        _hits += 1;
        _hitTotalMs += reactionMs;
        _tappedThisStimulus = true;
        _records.add(
          _AttentionRecord(
            index: _step,
            symbol: _current,
            target: true,
            tapped: true,
            reactionMs: reactionMs,
          ),
        );
        _current = '-';
      } else {
        _falseAlarms += 1;
        _tappedThisStimulus = true;
        _records.add(
          _AttentionRecord(
            index: _step,
            symbol: _current,
            target: false,
            tapped: true,
            reactionMs: reactionMs,
          ),
        );
        _current = '-';
      }
      _tapFeedbackCorrect = correctTap;
      _tapFeedbackSerial += 1;
    });
  }

  void _showTapFeedback({required bool? correct}) {
    final serial = _tapFeedbackSerial + 1;
    setState(() {
      _tapFeedbackCorrect = correct;
      _tapFeedbackSerial = serial;
    });
    Future<void>.delayed(const Duration(milliseconds: 180), () {
      if (!mounted || _tapFeedbackSerial != serial) {
        return;
      }
      setState(() => _tapFeedbackCorrect = null);
    });
  }

  Future<void> _showReport() async {
    if (!mounted || _records.isEmpty || _reportDialogOpen) {
      return;
    }
    _reportDialogOpen = true;
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    try {
      await showDialog<void>(
        context: context,
        builder: (context) => _AttentionReportDialog(
          i18n: i18n,
          mode: _modeLabel(i18n, _roundMode),
          pace: _paceLabel(i18n, _roundPace),
          records: List<_AttentionRecord>.unmodifiable(_records),
          hits: _hits,
          misses: _misses,
          falseAlarms: _falseAlarms,
          correctRejects: _correctRejects,
        ),
      );
    } finally {
      _reportDialogOpen = false;
    }
  }

  String _modeLabel(AppI18n i18n, _AttentionMode mode) {
    return switch (mode) {
      _AttentionMode.goNoGo => i18n.t(
        'inline.ui.pages.toolbox_human_tests_cognition.go_no_go_99e38f',
      ),
      _AttentionMode.oddball => i18n.t(
        'inline.ui.pages.toolbox_human_tests_cognition.oddball_be575d',
      ),
      _AttentionMode.nBack => i18n.t(
        'inline.ui.pages.toolbox_human_tests_cognition.n_back_6585cf',
      ),
    };
  }

  String _paceLabel(AppI18n i18n, _AttentionPace pace) {
    return switch (pace) {
      _AttentionPace.calm => i18n.t(
        'inline.ui.pages.toolbox_human_tests_cognition.calm_ff9f62',
      ),
      _AttentionPace.standard => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.standard_b9acb5',
      ),
      _AttentionPace.fast => i18n.t(
        'inline.ui.pages.toolbox_human_tests_cognition.fast_89a69f',
      ),
    };
  }

  String _instruction(AppI18n i18n) {
    return switch (_mode) {
      _AttentionMode.goNoGo => i18n.t(
        'inline.ui.pages.toolbox_human_tests_cognition.tap_only_when_x_appears_b49baf',
      ),
      _AttentionMode.oddball => i18n.t(
        'inline.ui.pages.toolbox_human_tests_cognition.tap_the_rare_x_and_ignore_similar_distractors_820fd4',
      ),
      _AttentionMode.nBack => i18n.t(
        'inline.ui.pages.toolbox_human_tests_cognition.tap_when_the_current_symbol_matches_the_one_nback_step_s_2dd97c',
        params: <String, Object?>{'nBack': _nBack},
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    return _HumanTestScaffold(
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_cognition.sustained_attention_4512af',
      ),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests_cognition.go_no_go_oddball_and_n_back_attention_tasks_with_hit_mis_77dab0',
      ),
      accent: const Color(0xFF6D8657),
      icon: Icons.track_changes_rounded,
      status: _instruction(i18n),
      child: Builder(builder: (context) => _buildChallenge(context, i18n)),
    );
  }

  Widget _buildChallenge(BuildContext context, AppI18n i18n) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _HumanMetricWrap(
          metrics: <(String, String)>[
            (
              i18n.t('progress'),
              '$_step/${_step == 0 ? _stimulusCount : _roundCount}',
            ),
            (
              i18n.t('inline.ui.pages.toolbox_human_tests_action.hits_fe10b3'),
              '$_hits',
            ),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_auditory.misses_bcc2a1',
              ),
              '$_misses',
            ),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_cognition.false_taps_3eabd2',
              ),
              '$_falseAlarms',
            ),
            (
              i18n.t(
                'inline.ui.pages.toolbox_human_tests_bimanual.avg_reaction_2a9cf7',
              ),
              _averageReactionMs == 0
                  ? '-'
                  : _formatMilliseconds(_averageReactionMs),
            ),
          ],
        ),
        const SizedBox(height: 12),
        GestureDetector(
          onTap: _running ? _tap : _start,
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                height: 240,
                width: double.infinity,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  color: _target && _highlightTargets
                      ? const Color(0xFF6D8657).withValues(alpha: 0.18)
                      : Theme.of(context).colorScheme.surfaceContainerLow,
                ),
                child: Text(
                  _running
                      ? (_current == '-' ? '' : _current)
                      : i18n.t(
                          'inline.ui.pages.toolbox_human_tests_action.tap_to_start_9ab8b0',
                        ),
                  style: Theme.of(context).textTheme.displayMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              if (_tapFeedbackCorrect != null || _tapFeedbackSerial > 0)
                Positioned.fill(
                  child: IgnorePointer(
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey<int>(_tapFeedbackSerial),
                      tween: Tween<double>(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      builder: (context, value, child) {
                        final correct = _tapFeedbackCorrect;
                        final color = correct == null
                            ? theme.colorScheme.outline
                            : correct
                            ? const Color(0xFF3D8B63)
                            : theme.colorScheme.error;
                        return Center(
                          child: Opacity(
                            opacity: (1 - value).clamp(0.0, 1.0),
                            child: Transform.scale(
                              scale: 0.72 + value * 0.55,
                              child: Container(
                                width: 88,
                                height: 88,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: color.withValues(alpha: 0.15),
                                  border: Border.all(
                                    color: color.withValues(alpha: 0.72),
                                    width: 2,
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: Icon(
                                  correct == null
                                      ? Icons.do_not_disturb_on_rounded
                                      : correct
                                      ? Icons.check_rounded
                                      : Icons.close_rounded,
                                  color: color,
                                  size: 42,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (_HumanStageScope.focusedOf(context)) ...[
          const SizedBox(height: 10),
          Text(
            _instruction(i18n),
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: <Widget>[
            _HumanActionButton(
              label: _running
                  ? i18n.t(
                      'inline.ui.pages.toolbox_human_tests_cognition.tap_target_3bc5ca',
                    )
                  : i18n.t('toolbox.breathing.start'),
              icon: _running
                  ? Icons.ads_click_rounded
                  : Icons.play_arrow_rounded,
              onPressed: _running ? _tap : _start,
            ),
            OutlinedButton.icon(
              onPressed: _running ? _stop : null,
              icon: const Icon(Icons.stop_rounded),
              label: Text(i18n.t('stop')),
            ),
            OutlinedButton.icon(
              onPressed: _reset,
              icon: const Icon(Icons.restart_alt_rounded),
              label: Text(i18n.t('appearanceReset')),
            ),
            OutlinedButton.icon(
              onPressed: _running || _records.isEmpty
                  ? null
                  : () => unawaited(_showReport()),
              icon: const Icon(Icons.analytics_rounded),
              label: Text(i18n.t('toolbox.sleep.assist.reportCard')),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _HumanSettingsSection(
          title: i18n.t(
            'inline.ui.pages.toolbox_human_tests_cognition.attention_settings_9fc144',
          ),
          subtitle: i18n.t(
            'inline.ui.pages.toolbox_human_tests_cognition.choose_task_pace_target_ratio_and_total_stimuli_906b71',
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_cognition.task_mode_1bbc30',
                ),
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _AttentionMode.values
                    .map(
                      (mode) => ChoiceChip(
                        label: Text(_modeLabel(i18n, mode)),
                        selected: _mode == mode,
                        onSelected: _running
                            ? null
                            : (_) => setState(() => _mode = mode),
                      ),
                    )
                    .toList(growable: false),
              ),
              const SizedBox(height: 12),
              Text(
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_cognition.pace_194760',
                ),
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _AttentionPace.values
                    .map(
                      (pace) => ChoiceChip(
                        label: Text(_paceLabel(i18n, pace)),
                        selected: _pace == pace,
                        onSelected: _running
                            ? null
                            : (_) => setState(() => _pace = pace),
                      ),
                    )
                    .toList(growable: false),
              ),
              _LuckSettingSlider(
                label: i18n.t(
                  'inline.ui.pages.toolbox_human_tests_cognition.stimuli_39245f',
                ),
                valueText: '$_stimulusCount',
                value: _stimulusCount.toDouble(),
                min: 20,
                max: 100,
                divisions: 8,
                onChanged: _running
                    ? null
                    : (value) => setState(() => _stimulusCount = value.round()),
              ),
              _LuckSettingSlider(
                label: i18n.t(
                  'inline.ui.pages.toolbox_human_tests_cognition.target_ratio_9c4f91',
                ),
                valueText: '$_targetProbability%',
                value: _targetProbability.toDouble(),
                min: 10,
                max: 45,
                divisions: 7,
                onChanged: _running
                    ? null
                    : (value) =>
                          setState(() => _targetProbability = value.round()),
              ),
              if (_mode == _AttentionMode.nBack)
                _LuckSettingSlider(
                  label: i18n.t(
                    'inline.ui.pages.toolbox_human_tests_cognition.n_back_span_951523',
                  ),
                  valueText: '$_nBack',
                  value: _nBack.toDouble(),
                  min: 1,
                  max: 3,
                  divisions: 2,
                  onChanged: _running
                      ? null
                      : (value) => setState(() => _nBack = value.round()),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  i18n.t(
                    'inline.ui.pages.toolbox_human_tests_cognition.highlight_target_background_8bab12',
                  ),
                ),
                subtitle: Text(
                  i18n.t(
                    'inline.ui.pages.toolbox_human_tests_cognition.off_by_default_when_on_targets_tint_the_stage_for_practi_73a6de',
                  ),
                ),
                value: _highlightTargets,
                onChanged: _running
                    ? null
                    : (value) => setState(() => _highlightTargets = value),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AttentionReportDialog extends StatelessWidget {
  const _AttentionReportDialog({
    required this.i18n,
    required this.mode,
    required this.pace,
    required this.records,
    required this.hits,
    required this.misses,
    required this.falseAlarms,
    required this.correctRejects,
  });

  final AppI18n i18n;
  final String mode;
  final String pace;
  final List<_AttentionRecord> records;
  final int hits;
  final int misses;
  final int falseAlarms;
  final int correctRejects;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final targets = records.where((record) => record.target).length;
    final hitRate = targets <= 0 ? 0.0 : hits / targets;
    final nonTargets = records.length - targets;
    final falseRate = nonTargets == 0 ? 0.0 : falseAlarms / nonTargets;
    final reactionTimes = records
        .where((record) => record.target && record.reactionMs != null)
        .map((record) => record.reactionMs!)
        .toList(growable: false);
    final avgReaction = reactionTimes.isEmpty
        ? 0
        : (reactionTimes.fold<int>(0, (sum, value) => sum + value) /
                  reactionTimes.length)
              .round();
    final recommendation = targets == 0 || nonTargets == 0
        ? i18n.t('toolbox.human.report.no_sample')
        : hitRate >= 0.85 && falseRate <= 0.08
        ? i18n.t(
            'inline.ui.pages.toolbox_human_tests_cognition.hits_are_stable_and_false_alarms_are_low_increase_pace_o_ceac5d',
          )
        : falseAlarms > misses
        ? i18n.t(
            'inline.ui.pages.toolbox_human_tests_cognition.false_alarms_dominate_slow_down_and_practice_response_in_be6112',
          )
        : i18n.t(
            'inline.ui.pages.toolbox_human_tests_cognition.misses_are_high_start_with_calm_pace_and_a_higher_target_afb6bf',
          );
    return _HumanDialog(
      title: Text(
        i18n.t(
          'inline.ui.pages.toolbox_human_tests_cognition.attention_report_680b88',
        ),
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: <Widget>[
              _ColorVisionReportMetric(
                label: i18n.t(
                  'inline.ui.pages.toolbox_human_tests_cognition.hit_rate_b0ad7a',
                ),
                value: targets == 0 ? '-' : '${(hitRate * 100).round()}%',
              ),
              _ColorVisionReportMetric(
                label: i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.avg_reaction_2a9cf7',
                ),
                value: avgReaction == 0
                    ? '-'
                    : _formatMilliseconds(avgReaction),
              ),
              _ColorVisionReportMetric(
                label: i18n.t(
                  'inline.ui.pages.toolbox_human_tests_auditory.misses_bcc2a1',
                ),
                value: '$misses',
              ),
              _ColorVisionReportMetric(
                label: i18n.t(
                  'inline.ui.pages.toolbox_human_tests_cognition.false_taps_3eabd2',
                ),
                value: '$falseAlarms',
              ),
            ],
          ),
          const SizedBox(height: 12),
          _ColorVisionReportSection(
            title: i18n.t(
              'inline.ui.pages.practice_session_page.session_settings_35f8c2',
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                Chip(label: Text(mode)),
                Chip(label: Text(pace)),
                _ColorVisionReportMetric(
                  label: i18n.t(
                    'inline.ui.pages.toolbox_human_tests_cognition.stimuli_39245f',
                  ),
                  value: '${records.length}',
                ),
                _ColorVisionReportMetric(
                  label: i18n.t('toolbox.human.report.correct_rejections'),
                  value: '$correctRejects/$nonTargets',
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _ColorVisionReportSection(
            title: i18n.t(
              'inline.ui.pages.toolbox_human_tests_action.training_note_0dc151',
            ),
            child: Text(
              recommendation,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.35),
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(i18n.t('inline.plan295.life.close.370fb8697deb')),
        ),
      ],
    );
  }
}

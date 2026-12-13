part of 'toolbox_human_tests.dart';

class _BimanualCue {
  const _BimanualCue({
    required this.lane,
    required this.rule,
    required this.durationMs,
    this.holdMs = 0,
  });

  final _BimanualLane lane;
  final _BimanualRule rule;
  final int durationMs;
  final int holdMs;

  bool get isSuccessByTimeout => rule == _BimanualRule.decoy;
}

class _BimanualRoundRecord {
  const _BimanualRoundRecord({
    required this.cue,
    required this.correct,
    required this.milliseconds,
    required this.scoreDelta,
    required this.comboAfter,
    required this.syncGapMs,
  });

  final _BimanualCue cue;
  final bool correct;
  final int milliseconds;
  final int scoreDelta;
  final int comboAfter;
  final int syncGapMs;
}

class _BimanualCoordinationGame extends StatefulWidget {
  const _BimanualCoordinationGame();

  @override
  State<_BimanualCoordinationGame> createState() =>
      _BimanualCoordinationGameState();
}

class _BimanualCoordinationGameState extends State<_BimanualCoordinationGame> {
  static const Color _accent = BimanualCoordinationTestPage._accent;
  static const Color _leftAccent = BimanualCoordinationTestPage._leftAccent;
  static const Color _rightAccent = BimanualCoordinationTestPage._rightAccent;
  static const Color _dangerAccent = BimanualCoordinationTestPage._dangerAccent;

  final math.Random _random = math.Random();
  final Stopwatch _cueStopwatch = Stopwatch();
  final List<_BimanualRoundRecord> _records = <_BimanualRoundRecord>[];

  Timer? _cueTimer;
  Timer? _autoAdvanceTimer;
  Timer? _leftHoldTimer;
  Timer? _rightHoldTimer;

  _BimanualMode _mode = _BimanualMode.arcade;
  _BimanualCue? _cue;
  int _roundCount = 16;
  int _roundIndex = 0;
  int _score = 0;
  int _combo = 0;
  int _bestCombo = 0;
  int _leftHits = 0;
  int _rightHits = 0;
  int _mistakes = 0;
  int _syncWindowMs = 240;
  int _holdTargetMs = 360;
  int _paceLevel = 2;
  int _serial = 0;
  bool _running = false;
  bool _done = false;
  bool? _lastCorrect;
  _BimanualLane? _firstSyncLane;
  int _firstSyncMs = 0;
  bool _leftHeld = false;
  bool _rightHeld = false;
  bool _holdCompleted = false;

  int get _correctCount => _records.where((item) => item.correct).length;

  double get _accuracy {
    if (_records.isEmpty) {
      return 0;
    }
    return _correctCount / _records.length;
  }

  int get _averageMs {
    final items = _records
        .where((item) => item.correct && item.cue.rule != _BimanualRule.decoy)
        .toList(growable: false);
    if (items.isEmpty) {
      return 0;
    }
    final total = items.fold<int>(0, (sum, item) => sum + item.milliseconds);
    return (total / items.length).round();
  }

  int get _averageSyncGap {
    final items = _records
        .where((item) => item.correct && item.syncGapMs > 0)
        .toList(growable: false);
    if (items.isEmpty) {
      return 0;
    }
    final total = items.fold<int>(0, (sum, item) => sum + item.syncGapMs);
    return (total / items.length).round();
  }

  @override
  void dispose() {
    _cancelTimers();
    _cueStopwatch
      ..stop()
      ..reset();
    super.dispose();
  }

  void _cancelTimers() {
    _cueTimer?.cancel();
    _autoAdvanceTimer?.cancel();
    _leftHoldTimer?.cancel();
    _rightHoldTimer?.cancel();
  }

  void _setMode(_BimanualMode mode) {
    if (_mode == mode || _running) {
      return;
    }
    setState(() {
      _mode = mode;
      _done = false;
      _lastCorrect = null;
    });
  }

  void _start() {
    _cancelTimers();
    _cueStopwatch
      ..stop()
      ..reset();
    setState(() {
      _records.clear();
      _roundIndex = 0;
      _score = 0;
      _combo = 0;
      _bestCombo = 0;
      _leftHits = 0;
      _rightHits = 0;
      _mistakes = 0;
      _running = true;
      _done = false;
      _lastCorrect = null;
      _serial += 1;
    });
    _beginCue();
  }

  void _reset() {
    _cancelTimers();
    _cueStopwatch
      ..stop()
      ..reset();
    setState(() {
      _records.clear();
      _cue = null;
      _roundIndex = 0;
      _score = 0;
      _combo = 0;
      _bestCombo = 0;
      _leftHits = 0;
      _rightHits = 0;
      _mistakes = 0;
      _running = false;
      _done = false;
      _lastCorrect = null;
      _firstSyncLane = null;
      _firstSyncMs = 0;
      _leftHeld = false;
      _rightHeld = false;
      _holdCompleted = false;
      _serial += 1;
    });
  }

  void _beginCue() {
    if (!mounted || !_running) {
      return;
    }
    if (_roundIndex >= _roundCount) {
      _finish();
      return;
    }
    _cancelTimers();
    final cue = _nextCue();
    setState(() {
      _cue = cue;
      _lastCorrect = null;
      _firstSyncLane = null;
      _firstSyncMs = 0;
      _leftHeld = false;
      _rightHeld = false;
      _holdCompleted = false;
      _serial += 1;
      _cueStopwatch
        ..reset()
        ..start();
    });
    _cueTimer = Timer(Duration(milliseconds: cue.durationMs), () {
      if (!mounted || !_running || _lastCorrect != null || _cue != cue) {
        return;
      }
      _completeCue(correct: cue.isSuccessByTimeout, syncGapMs: 0);
    });
  }

  _BimanualCue _nextCue() {
    final baseDuration = switch (_paceLevel) {
      1 => 1700,
      2 => 1350,
      3 => 1080,
      _ => 920,
    };
    final pressure = (_roundIndex / math.max(1, _roundCount - 1)).clamp(
      0.0,
      1.0,
    );
    final duration = (baseDuration - pressure * 260)
        .round()
        .clamp(680, 1800)
        .toInt();

    final rules = switch (_mode) {
      _BimanualMode.arcade => <_BimanualRule>[
        _BimanualRule.tap,
        _BimanualRule.tap,
        _BimanualRule.hold,
        _BimanualRule.mirror,
      ],
      _BimanualMode.splitBrain => <_BimanualRule>[
        _BimanualRule.tap,
        _BimanualRule.hold,
        _BimanualRule.mirror,
        _BimanualRule.decoy,
      ],
      _BimanualMode.conductor => <_BimanualRule>[
        _BimanualRule.tap,
        _BimanualRule.tap,
        _BimanualRule.mirror,
      ],
    };
    final rule = _sample(_random, rules);

    final lane = switch (rule) {
      _BimanualRule.mirror => _BimanualLane.both,
      _BimanualRule.decoy => _sample(_random, <_BimanualLane>[
        _BimanualLane.left,
        _BimanualLane.right,
      ]),
      _ =>
        _random.nextInt(5) == 0
            ? _BimanualLane.both
            : _sample(_random, <_BimanualLane>[
                _BimanualLane.left,
                _BimanualLane.right,
              ]),
    };

    return _BimanualCue(
      lane: lane,
      rule: rule,
      durationMs: duration,
      holdMs: rule == _BimanualRule.hold ? _holdTargetMs : 0,
    );
  }

  void _tapLane(_BimanualLane lane) {
    final cue = _cue;
    if (!_running || _lastCorrect != null || cue == null) {
      return;
    }
    HapticFeedback.selectionClick();
    if (cue.rule == _BimanualRule.decoy) {
      _completeCue(correct: false, syncGapMs: 0);
      return;
    }
    if (cue.rule == _BimanualRule.hold) {
      _completeCue(correct: false, syncGapMs: 0);
      return;
    }
    if (cue.rule == _BimanualRule.mirror || cue.lane == _BimanualLane.both) {
      _handleSyncTap(lane);
      return;
    }
    _completeCue(correct: lane == cue.lane, syncGapMs: 0);
  }

  void _handleSyncTap(_BimanualLane lane) {
    if (lane == _BimanualLane.both) {
      return;
    }
    if (_firstSyncLane == null) {
      setState(() {
        _firstSyncLane = lane;
        _firstSyncMs = _cueStopwatch.elapsedMilliseconds;
      });
      _autoAdvanceTimer?.cancel();
      _autoAdvanceTimer = Timer(Duration(milliseconds: _syncWindowMs), () {
        if (!mounted || _lastCorrect != null) {
          return;
        }
        _completeCue(correct: false, syncGapMs: 0);
      });
      return;
    }
    if (_firstSyncLane == lane) {
      _completeCue(correct: false, syncGapMs: 0);
      return;
    }
    final gap = math.max(1, _cueStopwatch.elapsedMilliseconds - _firstSyncMs);
    _completeCue(correct: gap <= _syncWindowMs, syncGapMs: gap);
  }

  void _setHold(_BimanualLane lane, bool value) {
    final cue = _cue;
    if (!_running || _lastCorrect != null || cue == null) {
      return;
    }
    if (lane == _BimanualLane.left) {
      _leftHoldTimer?.cancel();
      setState(() => _leftHeld = value);
    } else if (lane == _BimanualLane.right) {
      _rightHoldTimer?.cancel();
      setState(() => _rightHeld = value);
    }
    if (!value) {
      return;
    }
    if (cue.rule != _BimanualRule.hold) {
      return;
    }
    final targetMatches = cue.lane == _BimanualLane.both || cue.lane == lane;
    if (!targetMatches) {
      _completeCue(correct: false, syncGapMs: 0);
      return;
    }
    final timer = Timer(Duration(milliseconds: cue.holdMs), () {
      if (!mounted || _lastCorrect != null || _cue != cue) {
        return;
      }
      final completed = cue.lane == _BimanualLane.both
          ? _leftHeld && _rightHeld
          : lane == _BimanualLane.left
          ? _leftHeld
          : _rightHeld;
      if (completed && !_holdCompleted) {
        _holdCompleted = true;
        _completeCue(correct: true, syncGapMs: 0);
      }
    });
    if (lane == _BimanualLane.left) {
      _leftHoldTimer = timer;
    } else {
      _rightHoldTimer = timer;
    }
  }

  void _completeCue({required bool correct, required int syncGapMs}) {
    final cue = _cue;
    if (!_running || _lastCorrect != null || cue == null) {
      return;
    }
    _cueTimer?.cancel();
    _autoAdvanceTimer?.cancel();
    _leftHoldTimer?.cancel();
    _rightHoldTimer?.cancel();
    _cueStopwatch.stop();
    final elapsed = math.max(1, _cueStopwatch.elapsedMilliseconds);
    final fastBonus = correct
        ? ((cue.durationMs - elapsed) / 70).clamp(0, 10).round()
        : 0;
    final syncBonus = correct && syncGapMs > 0
        ? ((_syncWindowMs - syncGapMs) / 35).round()
        : 0;
    final nextCombo = correct ? _combo + 1 : 0;
    final scoreDelta = correct ? 10 + fastBonus + syncBonus + nextCombo : -6;

    setState(() {
      _lastCorrect = correct;
      if (correct) {
        _combo = nextCombo;
        _bestCombo = math.max(_bestCombo, _combo);
        _score += scoreDelta;
        if (cue.lane == _BimanualLane.left || cue.lane == _BimanualLane.both) {
          _leftHits += 1;
        }
        if (cue.lane == _BimanualLane.right || cue.lane == _BimanualLane.both) {
          _rightHits += 1;
        }
      } else {
        _combo = 0;
        _mistakes += 1;
        _score = math.max(0, _score + scoreDelta);
      }
      _records.add(
        _BimanualRoundRecord(
          cue: cue,
          correct: correct,
          milliseconds: elapsed,
          scoreDelta: scoreDelta,
          comboAfter: _combo,
          syncGapMs: syncGapMs,
        ),
      );
      _roundIndex += 1;
      _done = _roundIndex >= _roundCount;
      if (_done) {
        _running = false;
      }
      _leftHeld = false;
      _rightHeld = false;
      _serial += 1;
    });

    HapticFeedback.lightImpact();
    _autoAdvanceTimer = Timer(const Duration(milliseconds: 520), () {
      if (!mounted) {
        return;
      }
      if (_done) {
        _finish();
      } else {
        _beginCue();
      }
    });
  }

  void _finish() {
    _cancelTimers();
    _cueStopwatch
      ..stop()
      ..reset();
    setState(() {
      _running = false;
      _done = true;
      _leftHeld = false;
      _rightHeld = false;
    });
    unawaited(_showReport());
  }

  String _modeLabel(AppI18n i18n, _BimanualMode mode) {
    return switch (mode) {
      _BimanualMode.arcade => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.arcade_mix_6926c9',
      ),
      _BimanualMode.splitBrain => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.split_brain_storm_384da2',
      ),
      _BimanualMode.conductor => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.rhythm_conductor_ef4a31',
      ),
    };
  }

  String _ruleLabel(AppI18n i18n, _BimanualRule rule) {
    return switch (rule) {
      _BimanualRule.tap => i18n.t('inline.plan294.woodfish.tap_04839a81'),
      _BimanualRule.hold => i18n.t(
        'inline.plan295.breathing.hold.655746dd3985',
      ),
      _BimanualRule.mirror => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.sync_16bba2',
      ),
      _BimanualRule.decoy => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.trap_9ad260',
      ),
    };
  }

  String _laneLabel(AppI18n i18n, _BimanualLane lane) {
    return switch (lane) {
      _BimanualLane.left => i18n.t('toolbox.breathing.left'),
      _BimanualLane.right => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.right_00d88b',
      ),
      _BimanualLane.both => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.both_897ba3',
      ),
    };
  }

  String _cueInstruction(AppI18n i18n) {
    final cue = _cue;
    if (!_running || cue == null) {
      return i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.pick_a_mode_and_start_keep_both_hands_on_the_left_and_ri_23b62b',
      );
    }
    return switch (cue.rule) {
      _BimanualRule.tap =>
        cue.lane == _BimanualLane.both
            ? i18n.t(
                'inline.ui.pages.toolbox_human_tests_bimanual.tap_both_pads_nearly_together_2c1a5c',
              )
            : i18n.t(
                'inline.ui.pages.toolbox_human_tests_bimanual.tap_the_lanelabel_i18n_cue_lane_pad_ab65df',
                params: <String, Object?>{
                  'laneLabelCueLane': _laneLabel(i18n, cue.lane),
                },
              ),
      _BimanualRule.hold =>
        cue.lane == _BimanualLane.both
            ? i18n.t(
                'inline.ui.pages.toolbox_human_tests_bimanual.hold_both_pads_until_charge_completes_902b4b',
              )
            : i18n.t(
                'inline.ui.pages.toolbox_human_tests_bimanual.hold_the_lanelabel_i18n_cue_lane_pad_4a8932',
                params: <String, Object?>{
                  'laneLabelCueLane': _laneLabel(i18n, cue.lane),
                },
              ),
      _BimanualRule.mirror => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.mirror_cue_strike_left_and_right_within_the_sync_window_98fa82',
      ),
      _BimanualRule.decoy => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.trap_cue_press_nothing_6be59f',
      ),
    };
  }

  Color _laneAccent(_BimanualLane lane) {
    return switch (lane) {
      _BimanualLane.left => _leftAccent,
      _BimanualLane.right => _rightAccent,
      _BimanualLane.both => _accent,
    };
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final cue = _cue;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _HumanMetricWrap(
          metrics: <(String, String)>[
            (i18n.t('progress'), '$_roundIndex/$_roundCount'),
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
                'inline.ui.pages.toolbox_human_tests_bimanual.avg_reaction_2a9cf7',
              ),
              _averageMs == 0 ? '-' : _formatMilliseconds(_averageMs),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _HumanPanel(
          padding: const EdgeInsets.all(14),
          child: _BimanualStage(
            serial: _serial,
            cue: cue,
            running: _running,
            done: _done,
            lastCorrect: _lastCorrect,
            leftHeld: _leftHeld,
            rightHeld: _rightHeld,
            firstSyncLane: _firstSyncLane,
            modeLabel: _modeLabel(i18n, _mode),
            instruction: _cueInstruction(i18n),
            ruleLabel: cue == null ? '-' : _ruleLabel(i18n, cue.rule),
            laneLabel: cue == null ? '-' : _laneLabel(i18n, cue.lane),
            syncWindowMs: _syncWindowMs,
            onTapLeft: () => _tapLane(_BimanualLane.left),
            onTapRight: () => _tapLane(_BimanualLane.right),
            onHoldLeft: (value) => _setHold(_BimanualLane.left, value),
            onHoldRight: (value) => _setHold(_BimanualLane.right, value),
            laneAccent: _laneAccent,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: <Widget>[
            _HumanActionButton(
              label: _running
                  ? i18n.t(
                      'inline.ui.pages.practice_session_page.restart_8b7fcc',
                    )
                  : i18n.t(
                      'inline.ui.pages.toolbox_human_tests_action.start_challenge_9e0ecb',
                    ),
              icon: _running ? Icons.replay_rounded : Icons.play_arrow_rounded,
              onPressed: _start,
            ),
            OutlinedButton.icon(
              onPressed: _reset,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(i18n.t('appearanceReset')),
            ),
            OutlinedButton.icon(
              onPressed: _records.isEmpty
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
            'inline.ui.pages.toolbox_human_tests_bimanual.bimanual_game_settings_484e71',
          ),
          subtitle: i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.choose_mode_rounds_pace_sync_window_and_hold_duration_se_7dbb49',
          ),
          child: _buildSettings(context, i18n),
        ),
        if (_records.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          _BimanualRecentPanel(records: _records, i18n: i18n),
        ],
      ],
    );
  }

  Widget _buildSettings(BuildContext context, AppI18n i18n) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          i18n.t('inline.ui.pages.toolbox_human_tests_action.game_mode_e4d1de'),
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _BimanualMode.values
              .map(
                (mode) => ChoiceChip(
                  label: Text(_modeLabel(i18n, mode)),
                  selected: _mode == mode,
                  onSelected: _running ? null : (_) => _setMode(mode),
                ),
              )
              .toList(growable: false),
        ),
        const SizedBox(height: 12),
        Text(i18n.t('inline.plan294.breathing.rounds_06b0afec')),
        Slider(
          value: _roundCount.toDouble(),
          min: 8,
          max: 30,
          divisions: 11,
          label: '$_roundCount',
          onChanged: _running
              ? null
              : (value) => setState(() => _roundCount = value.round()),
        ),
        Text(
          i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.pace_level_029663',
          ),
        ),
        Slider(
          value: _paceLevel.toDouble(),
          min: 1,
          max: 4,
          divisions: 3,
          label: '$_paceLevel',
          onChanged: _running
              ? null
              : (value) => setState(() => _paceLevel = value.round()),
        ),
        Text(
          i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.sync_window_d62f6b',
          ),
        ),
        Slider(
          value: _syncWindowMs.toDouble(),
          min: 120,
          max: 520,
          divisions: 10,
          label: '$_syncWindowMs ms',
          onChanged: _running
              ? null
              : (value) => setState(() => _syncWindowMs = value.round()),
        ),
        Text(
          i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.hold_charge_48b575',
          ),
        ),
        Slider(
          value: _holdTargetMs.toDouble(),
          min: 220,
          max: 720,
          divisions: 10,
          label: '$_holdTargetMs ms',
          onChanged: _running
              ? null
              : (value) => setState(() => _holdTargetMs = value.round()),
        ),
      ],
    );
  }

  Future<void> _showReport() async {
    if (!mounted || _records.isEmpty) {
      return;
    }
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    await showDialog<void>(
      context: context,
      builder: (context) => _BimanualReportDialog(
        i18n: i18n,
        mode: _modeLabel(i18n, _mode),
        records: List<_BimanualRoundRecord>.unmodifiable(_records),
        score: _score,
        bestCombo: _bestCombo,
        mistakes: _mistakes,
        leftHits: _leftHits,
        rightHits: _rightHits,
        averageMs: _averageMs,
        averageSyncGap: _averageSyncGap,
        accuracy: _accuracy,
      ),
    );
  }
}

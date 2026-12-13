part of 'toolbox_human_tests.dart';

extension _BrainSplitPlans on _BimanualBrainSplitGameState {
  void _applyDifficultyPreset(_BimanualDifficulty difficulty) {
    _difficulty = difficulty;
    switch (difficulty) {
      case _BimanualDifficulty.relaxed:
        _traceNodeCount = 5;
        _traceMinAngleDegrees = 55;
        _traceSegmentMode = _BrainSplitTraceSegmentMode.straight;
        _traceColorSegments = true;
        _bounceSpeedScale = 0.86;
        _bounceBallRadius = 0.050;
        _bounceBallCount = 1;
        _bounceCollisionAcceleration = false;
        _bouncePaddleWidth = 0.32;
        _bouncePaddleHeight = 0.050;
        _bounceTargetRallies = 4;
        _climbStepCount = 5;
        _climbPlatformSpeedLevel = 1;
        _climbPlatformWidth = 0.40;
        _climbPlatformWidthRandomness = 0.00;
      case _BimanualDifficulty.standard:
        _traceNodeCount = 6;
        _traceMinAngleDegrees = 42;
        _traceSegmentMode = _BrainSplitTraceSegmentMode.straight;
        _traceColorSegments = false;
        _bounceSpeedScale = 1.08;
        _bounceBallRadius = 0.043;
        _bounceBallCount = 1;
        _bounceCollisionAcceleration = false;
        _bouncePaddleWidth = 0.26;
        _bouncePaddleHeight = 0.045;
        _bounceTargetRallies = 6;
        _climbStepCount = 7;
        _climbPlatformSpeedLevel = 2;
        _climbPlatformWidth = 0.32;
        _climbPlatformWidthRandomness = 0.08;
      case _BimanualDifficulty.hard:
        _traceNodeCount = 8;
        _traceMinAngleDegrees = 32;
        _traceSegmentMode = _BrainSplitTraceSegmentMode.random;
        _traceColorSegments = true;
        _bounceSpeedScale = 1.32;
        _bounceBallRadius = 0.038;
        _bounceBallCount = 2;
        _bounceCollisionAcceleration = true;
        _bouncePaddleWidth = 0.22;
        _bouncePaddleHeight = 0.038;
        _bounceTargetRallies = 8;
        _climbStepCount = 9;
        _climbPlatformSpeedLevel = 3;
        _climbPlatformWidth = 0.26;
        _climbPlatformWidthRandomness = 0.11;
      case _BimanualDifficulty.expert:
        _traceNodeCount = 9;
        _traceMinAngleDegrees = 24;
        _traceSegmentMode = _BrainSplitTraceSegmentMode.random;
        _traceColorSegments = true;
        _bounceSpeedScale = 1.55;
        _bounceBallRadius = 0.034;
        _bounceBallCount = 3;
        _bounceCollisionAcceleration = true;
        _bouncePaddleWidth = 0.19;
        _bouncePaddleHeight = 0.032;
        _bounceTargetRallies = 10;
        _climbStepCount = 11;
        _climbPlatformSpeedLevel = 4;
        _climbPlatformWidth = 0.22;
        _climbPlatformWidthRandomness = 0.14;
    }
  }

  _BrainSplitRoundPlan _buildRoundPlan() {
    final i18n = _i18n;
    final baseDuration = switch (_paceLevel) {
      1 => 18200,
      2 => 14800,
      3 => 12200,
      _ => 10400,
    };
    final pressure = (_roundIndex / math.max(1, _roundCount - 1)).clamp(
      0.0,
      1.0,
    );
    final duration = ((baseDuration - pressure * 3400) * _difficultyTimeFactor)
        .round()
        .clamp(6400, 22000)
        .toInt();
    final serialSeed = _infiniteMode
        ? _roundIndex + _mistakes * 19 + _score * 3
        : _roundIndex;
    final left = _buildTaskSpec(
      _BimanualSide.left,
      _leftTaskType,
      serialSeed + 11,
    );
    final right = _buildTaskSpec(
      _BimanualSide.right,
      _rightTaskType,
      serialSeed + 37,
    );
    final leftActive = _isSideActive(_BimanualSide.left);
    final rightActive = _isSideActive(_BimanualSide.right);
    final label = _singleSidePractice
        ? i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.sidelabel_i18n_practiceside_only_tasklabel_i18n_practice_4f3967',
            params: <String, Object?>{
              'sideLabelPracticeSide': _sideLabel(i18n, _practiceSide),
              'leftLeftTaskTypeRightTaskType': _taskLabel(
                i18n,
                _practiceSide == _BimanualSide.left ? left.type : right.type,
              ),
            },
          )
        : _pairLabel(i18n, left.type, right.type);

    return _BrainSplitRoundPlan(
      label: label,
      left: left,
      right: right,
      leftActive: leftActive,
      rightActive: rightActive,
      durationMs: math.max(
        duration,
        math.max(
          leftActive ? _minimumLaneTime(left) : 0,
          rightActive ? _minimumLaneTime(right) : 0,
        ),
      ),
      syncWindowMs: _syncWindowMs,
    );
  }

  // Leave enough time for the selected number of full returns or jumps.
  int _minimumLaneTime(_BrainSplitTaskSpec spec) {
    return switch (spec.type) {
      _BimanualTaskType.trace => 0,
      _BimanualTaskType.bounce =>
        1800 +
            (spec.targetCount *
                    1950 /
                    (spec.speedScale * math.sqrt(spec.ballCount)))
                .ceil(),
      _BimanualTaskType.climb =>
        1500 +
            spec.targetCount * 720 +
            spec.climbPlatforms
                    .where((item) => item.requiredCharge > 0)
                    .length *
                _holdTargetMs,
    };
  }

  double get _difficultyTimeFactor {
    return switch (_difficulty) {
      _BimanualDifficulty.relaxed => 1.18,
      _BimanualDifficulty.standard => 1.0,
      _BimanualDifficulty.hard => 0.9,
      _BimanualDifficulty.expert => 0.78,
    };
  }

  int get _difficultyIndex => _BimanualDifficulty.values.indexOf(_difficulty);

  _BrainSplitTaskSpec _buildTaskSpec(
    _BimanualSide side,
    _BimanualTaskType type,
    int seed,
  ) {
    return switch (type) {
      _BimanualTaskType.trace => _buildTraceSpec(side, seed),
      _BimanualTaskType.bounce => _buildBounceSpec(side, seed),
      _BimanualTaskType.climb => _buildClimbSpec(side, seed),
    };
  }

  _BrainSplitTaskSpec _buildTraceSpec(_BimanualSide side, int seed) {
    final i18n = _i18n;
    final pattern = _resolvedTracePattern(seed);
    final patternLabel = _tracePatternLabel(i18n, pattern);
    final lineStyleLabel = _traceLineStyleLabel(i18n, _traceLineStyle);
    final sideLabel = _sideLabel(i18n, side);
    final nodes = _traceNodeCount;
    final threshold = (0.145 - _difficultyIndex * 0.014).clamp(0.085, 0.16);
    return _BrainSplitTaskSpec(
      type: _BimanualTaskType.trace,
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.sidelabel_trace_patternlabel_882d11',
        params: <String, Object?>{
          'sideLabel': sideLabel,
          'patternLabel': patternLabel,
        },
      ),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.trace_nodes_seeded_geometry_nodes_as_one_linestylelabel_397e8d',
        params: <String, Object?>{
          'nodes': nodes,
          'lineStyleLabel': lineStyleLabel,
        },
      ),
      goalText: i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.finish_random_patternlabel_419d0e',
        params: <String, Object?>{'patternLabel': patternLabel},
      ),
      accent: _BimanualBrainSplitGameState._traceAccent,
      seed: seed,
      difficulty: _difficulty,
      tracePattern: pattern,
      traceLineStyle: _traceLineStyle,
      traceNodeCount: nodes,
      traceThreshold: threshold.toDouble(),
      traceSegmentMode: _traceSegmentMode,
      traceMinAngleDegrees: _traceMinAngleDegrees,
      traceColorSegments: _traceColorSegments,
    );
  }

  _BrainSplitTaskSpec _buildBounceSpec(_BimanualSide side, int seed) {
    final i18n = _i18n;
    final sideLabel = _sideLabel(i18n, side);
    final rallies = _bounceTargetRallies;
    final speedScale = _bounceSpeedScale;
    final paddleWidth = _bouncePaddleWidth;
    final ballRadius = _bounceBallRadius;
    final bounceObstacles = _buildBounceObstacles(seed);
    return _BrainSplitTaskSpec(
      type: _BimanualTaskType.bounce,
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.sidelabel_bounce_17baa0',
        params: <String, Object?>{'sideLabel': sideLabel},
      ),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.drag_from_the_lower_control_strip_the_ball_rebounds_off_e183b8',
        params: <String, Object?>{
          'speedScale': speedScale.toStringAsFixed(2),
          'rallies': rallies,
        },
      ),
      goalText: i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.keep_rallies_rallies_98e103',
        params: <String, Object?>{'rallies': rallies},
      ),
      accent: _BimanualBrainSplitGameState._bounceAccent,
      seed: seed,
      difficulty: _difficulty,
      targetCount: rallies,
      speedScale: speedScale,
      ballRadius: ballRadius.toDouble(),
      ballCount: _bounceBallCount,
      collisionAcceleration: _bounceCollisionAcceleration,
      paddleWidth: paddleWidth,
      paddleHeight: _bouncePaddleHeight,
      bounceObstacles: bounceObstacles,
    );
  }

  _BrainSplitTaskSpec _buildClimbSpec(_BimanualSide side, int seed) {
    final i18n = _i18n;
    final sideLabel = _sideLabel(i18n, side);
    final steps = _climbStepCount;
    final platformSpeed = (0.78 + _climbPlatformSpeedLevel * 0.18)
        .clamp(0.55, 1.65)
        .toDouble();
    final platforms = _buildClimbPlatforms(steps, seed, platformSpeed);
    return _BrainSplitTaskSpec(
      type: _BimanualTaskType.climb,
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.sidelabel_high_jump_8dea68',
        params: <String, Object?>{'sideLabel': sideLabel},
      ),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.time_the_moving_platforms_tap_or_charge_based_on_difficu_e0c9c2',
        params: <String, Object?>{'steps': steps},
      ),
      goalText: i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.reach_level_steps_12849e',
        params: <String, Object?>{'steps': steps},
      ),
      accent: _BimanualBrainSplitGameState._climbAccent,
      seed: seed,
      difficulty: _difficulty,
      targetCount: steps,
      speedScale: platformSpeed,
      platformWidth: _climbPlatformWidth,
      platformWidthRandomness: _climbPlatformWidthRandomness,
      climbPlatforms: platforms,
    );
  }

  List<_BrainSplitBounceObstacle> _buildBounceObstacles(int seed) {
    final random = math.Random(seed * 97 + _difficultyIndex * 131);
    final count = (_difficultyIndex + 1 + seed % 2).clamp(1, 5).toInt();
    return List<_BrainSplitBounceObstacle>.generate(count, (index) {
      final column = count == 1 ? 0.5 : (index + 1) / (count + 1);
      final jitterX = (random.nextDouble() - 0.5) * 0.12;
      final centerY = 0.22 + random.nextDouble() * 0.42;
      final radius = (0.038 + random.nextDouble() * 0.020)
          .clamp(0.034, 0.064)
          .toDouble();
      return _BrainSplitBounceObstacle(
        center: Offset(
          (column + jitterX).clamp(0.18, 0.82).toDouble(),
          centerY.clamp(0.18, 0.66).toDouble(),
        ),
        radius: radius,
      );
    });
  }

  List<_BrainSplitJumpPlatform> _buildClimbPlatforms(
    int steps,
    int seed,
    double platformSpeed,
  ) {
    final random = math.Random(seed * 173 + _difficultyIndex * 41);
    return List<_BrainSplitJumpPlatform>.generate(steps, (index) {
      final level = index + 1;
      final randomWidthOffset = _climbPlatformWidthRandomness <= 0
          ? 0.0
          : (random.nextDouble() * 2 - 1) * _climbPlatformWidthRandomness;
      final width =
          (_climbPlatformWidth -
                  _difficultyIndex * 0.010 -
                  level * 0.002 +
                  randomWidthOffset)
              .clamp(0.16, 0.46)
              .toDouble();
      final speed =
          (platformSpeed * (0.33 + random.nextDouble() * 0.24 + level * 0.012))
              .clamp(0.22, 0.86)
              .toDouble();
      final requiresCharge = switch (_difficulty) {
        _BimanualDifficulty.relaxed => false,
        _BimanualDifficulty.standard => level >= 4 && level.isEven,
        _BimanualDifficulty.hard => level >= 3,
        _BimanualDifficulty.expert => level >= 2,
      };
      final requiredCharge = requiresCharge
          ? (0.44 + _difficultyIndex * 0.08 + random.nextDouble() * 0.15)
                .clamp(0.48, 0.9)
                .toDouble()
          : 0.0;
      return _BrainSplitJumpPlatform(
        level: level,
        width: width,
        speed: speed,
        phase: random.nextDouble(),
        requiredCharge: requiredCharge,
      );
    });
  }

  _BrainSplitTracePattern _resolvedTracePattern(int seed) {
    if (_tracePattern != _BrainSplitTracePattern.mixed) {
      return _tracePattern;
    }
    const patterns = <_BrainSplitTracePattern>[
      _BrainSplitTracePattern.zigzag,
      _BrainSplitTracePattern.wave,
      _BrainSplitTracePattern.star,
      _BrainSplitTracePattern.spiral,
      _BrainSplitTracePattern.box,
      _BrainSplitTracePattern.steps,
      _BrainSplitTracePattern.loop,
      _BrainSplitTracePattern.triangle,
      _BrainSplitTracePattern.square,
      _BrainSplitTracePattern.rectangle,
      _BrainSplitTracePattern.circle,
      _BrainSplitTracePattern.trapezoid,
      _BrainSplitTracePattern.diamond,
      _BrainSplitTracePattern.polyhedron,
    ];
    return patterns[seed % patterns.length];
  }

  String _pairLabel(
    AppI18n i18n,
    _BimanualTaskType left,
    _BimanualTaskType right,
  ) {
    final leftLabel = _taskLabel(i18n, left);
    final rightLabel = _taskLabel(i18n, right);
    return i18n.t(
      'inline.ui.pages.toolbox_human_tests_bimanual.leftlabel_rightlabel_d183a2',
      params: <String, Object?>{
        'leftLabel': leftLabel,
        'rightLabel': rightLabel,
      },
    );
  }

  String _taskLabel(AppI18n i18n, _BimanualTaskType type) {
    return switch (type) {
      _BimanualTaskType.trace => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.trace_44a484',
      ),
      _BimanualTaskType.bounce => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.bounce_16ab0f',
      ),
      _BimanualTaskType.climb => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.high_jump_f935f8',
      ),
    };
  }

  String _difficultyLabel(AppI18n i18n, _BimanualDifficulty difficulty) {
    return switch (difficulty) {
      _BimanualDifficulty.relaxed => i18n.t(
        'inline.plan295.daily_choice.relaxed.556d216b95e0',
      ),
      _BimanualDifficulty.standard => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.standard_b9acb5',
      ),
      _BimanualDifficulty.hard => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.hard_8e809b',
      ),
      _BimanualDifficulty.expert => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.expert_35af53',
      ),
    };
  }

  String _tracePatternLabel(AppI18n i18n, _BrainSplitTracePattern pattern) {
    return switch (pattern) {
      _BrainSplitTracePattern.mixed => i18n.t(
        'inline.ui.pages.practice_support.mixed_fba1b6',
      ),
      _BrainSplitTracePattern.zigzag => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.zigzag_6781df',
      ),
      _BrainSplitTracePattern.wave => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.wave_825f43',
      ),
      _BrainSplitTracePattern.star => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.star_aa7e91',
      ),
      _BrainSplitTracePattern.spiral => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.spiral_dfef2d',
      ),
      _BrainSplitTracePattern.box => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.box_fa69cf',
      ),
      _BrainSplitTracePattern.steps => i18n.t(
        'inline.plan295.daily_choice.steps.87e885ec3a89',
      ),
      _BrainSplitTracePattern.loop => i18n.t(
        'toolbox.sound.focus.stageLoopLabel',
      ),
      _BrainSplitTracePattern.triangle => i18n.t('toolbox.sound.deck.triangle'),
      _BrainSplitTracePattern.square => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.square_ea65c3',
      ),
      _BrainSplitTracePattern.rectangle => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.rectangle_9fe55e',
      ),
      _BrainSplitTracePattern.circle => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.circle_234e4e',
      ),
      _BrainSplitTracePattern.trapezoid => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.trapezoid_7629bf',
      ),
      _BrainSplitTracePattern.diamond => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.diamond_f4c0aa',
      ),
      _BrainSplitTracePattern.polyhedron => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.polyhedron_793458',
      ),
    };
  }

  String _traceLineStyleLabel(AppI18n i18n, _BrainSplitTraceLineStyle style) {
    return switch (style) {
      _BrainSplitTraceLineStyle.solid => i18n.t(
        'inline.plan295.life.solid.ab6af9a81131',
      ),
      _BrainSplitTraceLineStyle.dashed => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.dashed_c9bd7b',
      ),
      _BrainSplitTraceLineStyle.dotted => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.dotted_b3d903',
      ),
      _BrainSplitTraceLineStyle.ribbon => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.ribbon_dab563',
      ),
    };
  }

  String _traceSegmentModeLabel(
    AppI18n i18n,
    _BrainSplitTraceSegmentMode mode,
  ) {
    return switch (mode) {
      _BrainSplitTraceSegmentMode.straight => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.straight_c4e316',
      ),
      _BrainSplitTraceSegmentMode.curved => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.curved_9d3e6e',
      ),
      _BrainSplitTraceSegmentMode.random => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.random_722d44',
      ),
    };
  }

  String _sideLabel(AppI18n i18n, _BimanualSide side) {
    return switch (side) {
      _BimanualSide.left => i18n.t('toolbox.breathing.left'),
      _BimanualSide.right => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.right_00d88b',
      ),
    };
  }

  String _modeLabel(AppI18n i18n) {
    if (_singleSidePractice) {
      final taskType = _practiceSide == _BimanualSide.left
          ? _leftTaskType
          : _rightTaskType;
      return i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.sidelabel_i18n_practiceside_only_tasklabel_i18n_tasktype_cd496e',
        params: <String, Object?>{
          'sideLabelPracticeSide': _sideLabel(i18n, _practiceSide),
          'taskLabelTaskType': _taskLabel(i18n, taskType),
        },
      );
    }
    return _pairLabel(i18n, _leftTaskType, _rightTaskType);
  }

  String _timeLimitLabel(AppI18n i18n, int limitMs) {
    return switch (limitMs) {
      0 => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.unlimited_13e814',
      ),
      180000 => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.3_min_d57ae5',
      ),
      300000 => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.5_min_8cce26',
      ),
      600000 => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.10_min_ce9808',
      ),
      900000 => i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.15_min_be83cd',
      ),
      _ => _formatMilliseconds(limitMs),
    };
  }

  String _progressLabel(AppI18n i18n) {
    return _infiniteMode
        ? i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.endless_roundindex_1667b0',
            params: <String, Object?>{'roundIndex': _roundIndex},
          )
        : '$_roundIndex/$_roundCount';
  }
}

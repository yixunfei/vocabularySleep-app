import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../i18n/app_i18n.dart';
import '../../services/toolbox_schulte_engine.dart';
import '../../services/toolbox_schulte_prefs_service.dart';
import 'toolbox_tool_shell.dart';

part 'toolbox_mind_tools_schulte_panels.dart';

class SchulteGridTrainingCard extends StatefulWidget {
  const SchulteGridTrainingCard({super.key});

  @override
  State<SchulteGridTrainingCard> createState() =>
      _SchulteGridTrainingCardState();
}

enum _RunState { idle, running, cleared, timeout, jumpEnded }

typedef _SchulteContentStats = ({
  int total,
  int visible,
  int unique,
  int duplicateKinds,
  int hidden,
  int boardSize,
});

class _SchulteGridTrainingCardState extends State<SchulteGridTrainingCard> {
  final TextEditingController _contentController = TextEditingController();
  final math.Random _random = math.Random();

  Timer? _ticker;

  bool _restoringPrefs = false;
  bool _prefsReady = false;
  bool _modePanelExpanded = true;
  bool _contentPanelExpanded = false;
  bool _assistPanelExpanded = false;

  int _boardSize = 5;
  SchulteBoardShape _shape = SchulteBoardShape.square;
  SchultePlayMode _mode = SchultePlayMode.timer;
  SchulteSourceMode _sourceMode = SchulteSourceMode.numbers;
  SchulteContentSplitMode _splitMode = SchulteContentSplitMode.character;
  bool _stripWhitespace = true;
  bool _ignorePunctuation = false;
  int _countdownSeconds = 45;
  int _jumpSeconds = 60;
  bool _highlightNextTarget = true;
  bool _showMemoryHint = true;
  bool _hapticsEnabled = true;
  bool _wrongTapPenaltyEnabled = false;

  Map<String, int> _bestTimeMsByKey = <String, int>{};
  Map<String, SchulteJumpBestRecord> _bestJumpRecordByKey =
      <String, SchulteJumpBestRecord>{};

  late SchulteBoardData _board;
  Set<int> _clearedSlots = <int>{};
  int _nextIndex = 0;
  final _runClock = clock.stopwatch();
  final _displayTime = ValueNotifier<int>(0);
  int _mistakes = 0;
  int _penaltyMs = 0;
  int _jumpScore = 0;
  int _jumpBoards = 0;
  _RunState _runState = _RunState.idle;

  @override
  void initState() {
    super.initState();
    _contentController.addListener(_handleContentChanged);
    _board = _makeBoard();
    _resetSession();
    unawaited(_restorePrefs());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _runClock.stop();
    _displayTime.dispose();
    _contentController
      ..removeListener(_handleContentChanged)
      ..dispose();
    super.dispose();
  }

  AppI18n get _i18n => AppI18n(Localizations.localeOf(context).languageCode);
  int get _sessionDurationMs => switch (_mode) {
    SchultePlayMode.timer => 0,
    SchultePlayMode.countdown => _countdownSeconds * 1000,
    SchultePlayMode.jump => _jumpSeconds * 1000,
  };

  int get _customTokenLimit => schulteVisibleCustomTokenLimit(shape: _shape);

  List<String> get _allCustomTokens => buildSchulteContentTokens(
    _contentController.text,
    splitMode: _splitMode,
    stripWhitespace: _stripWhitespace,
    ignorePunctuation: _ignorePunctuation,
  );

  List<String> get _visibleCustomTokens => buildSchulteContentTokens(
    _contentController.text,
    splitMode: _splitMode,
    stripWhitespace: _stripWhitespace,
    ignorePunctuation: _ignorePunctuation,
    maxTokens: _customTokenLimit,
  );

  int get _resolvedBoardSize => _sourceMode == SchulteSourceMode.custom
      ? resolveSchulteCustomBoardSize(
          tokenCount: _visibleCustomTokens.length,
          shape: _shape,
        )
      : _boardSize;

  int get _effectiveElapsedMs => _runClock.elapsedMilliseconds + _penaltyMs;

  bool get _isRunFinished =>
      _runState == _RunState.cleared ||
      _runState == _RunState.timeout ||
      _runState == _RunState.jumpEnded;

  bool get _hasCurrentRecord => _mode == SchultePlayMode.jump
      ? _bestJumpRecordByKey.containsKey(_recordKey)
      : _bestTimeMsByKey.containsKey(_recordKey);

  bool get _hasAnyRecord =>
      _bestTimeMsByKey.isNotEmpty || _bestJumpRecordByKey.isNotEmpty;

  String get _recordKey => buildSchulteRecordKey(
    mode: _mode,
    shape: _shape,
    size: _resolvedBoardSize,
    durationSeconds: switch (_mode) {
      SchultePlayMode.timer => 0,
      SchultePlayMode.countdown => _countdownSeconds,
      SchultePlayMode.jump => _jumpSeconds,
    },
    sourceMode: _sourceMode,
    contentSignature: buildSchulteContentSignature(
      sourceMode: _sourceMode,
      customText: _contentController.text,
      splitMode: _splitMode,
      stripWhitespace: _stripWhitespace,
      ignorePunctuation: _ignorePunctuation,
      maxTokens: _customTokenLimit,
    ),
  );

  String? get _nextTarget =>
      _nextIndex < _board.sequence.length ? _board.sequence[_nextIndex] : null;

  Future<void> _restorePrefs() async {
    final prefs = await ToolboxSchultePrefsService.load();
    if (!mounted) return;

    _restoringPrefs = true;
    _contentController.text = prefs.customText;

    setState(() {
      _boardSize = prefs.boardSize;
      _shape = SchulteBoardShape.fromId(prefs.shapeId);
      _mode = SchultePlayMode.fromId(prefs.modeId);
      _sourceMode = SchulteSourceMode.fromId(prefs.sourceModeId);
      _splitMode = SchulteContentSplitMode.fromId(prefs.contentSplitModeId);
      _stripWhitespace = prefs.stripWhitespace;
      _ignorePunctuation = prefs.ignorePunctuation;
      _countdownSeconds = prefs.countdownSeconds;
      _jumpSeconds = prefs.jumpSeconds;
      _highlightNextTarget = prefs.highlightNextTarget;
      _showMemoryHint = prefs.showMemoryHint;
      _hapticsEnabled = prefs.hapticsEnabled;
      _wrongTapPenaltyEnabled = prefs.wrongTapPenaltyEnabled;
      _bestTimeMsByKey = Map<String, int>.from(prefs.bestTimeMsByKey);
      _bestJumpRecordByKey = Map<String, SchulteJumpBestRecord>.from(
        prefs.bestJumpRecordByKey,
      );
      _modePanelExpanded = true;
      _contentPanelExpanded = _sourceMode == SchulteSourceMode.custom;
      _assistPanelExpanded = false;
      _board = _makeBoard();
      _resetSession();
      _prefsReady = true;
    });

    _restoringPrefs = false;
  }

  SchulteBoardData _makeBoard() {
    return buildSchulteBoard(
      size: _boardSize,
      shape: _shape,
      sourceMode: _sourceMode,
      customText: _contentController.text,
      splitMode: _splitMode,
      stripWhitespace: _stripWhitespace,
      ignorePunctuation: _ignorePunctuation,
      maxCustomTokenCount: _customTokenLimit,
      random: _random,
    );
  }

  void _persist() {
    if (!_prefsReady || _restoringPrefs) return;

    unawaited(
      ToolboxSchultePrefsService.save(
        SchulteGridPrefsState(
          boardSize: _boardSize,
          shapeId: _shape.id,
          modeId: _mode.id,
          sourceModeId: _sourceMode.id,
          customText: _contentController.text,
          contentSplitModeId: _splitMode.id,
          stripWhitespace: _stripWhitespace,
          ignorePunctuation: _ignorePunctuation,
          countdownSeconds: _countdownSeconds,
          jumpSeconds: _jumpSeconds,
          highlightNextTarget: _highlightNextTarget,
          showMemoryHint: _showMemoryHint,
          hapticsEnabled: _hapticsEnabled,
          wrongTapPenaltyEnabled: _wrongTapPenaltyEnabled,
          bestTimeMsByKey: Map<String, int>.from(_bestTimeMsByKey),
          bestJumpRecordByKey: Map<String, SchulteJumpBestRecord>.from(
            _bestJumpRecordByKey,
          ),
        ),
      ),
    );
  }

  void _resetSession() {
    _ticker?.cancel();
    _ticker = null;
    _clearedSlots = <int>{};
    _nextIndex = 0;
    _runClock
      ..stop()
      ..reset();
    _displayTime.value = _sessionDurationMs;
    _mistakes = 0;
    _penaltyMs = 0;
    _jumpScore = 0;
    _jumpBoards = 0;
    _runState = _RunState.idle;
  }

  void _handleContentChanged() {
    if (_restoringPrefs) return;
    setState(() {
      _board = _makeBoard();
      _resetSession();
    });
    _persist();
  }

  void _updateConfig(VoidCallback change) {
    setState(() {
      change();
      _board = _makeBoard();
      _resetSession();
    });
    _persist();
  }

  void _toggle(VoidCallback change) {
    setState(change);
    _persist();
  }

  void _restartRound() {
    setState(() {
      _board = _makeBoard();
      _resetSession();
    });
  }

  void _reshuffleBoard() {
    setState(() {
      _board = _makeBoard();
      _clearedSlots = <int>{};
      _nextIndex = 0;
      if (_isRunFinished) _resetSession();
    });
  }

  void _safeHaptic(Future<void> Function() feedback) {
    if (!_hapticsEnabled) return;
    unawaited(feedback().catchError((_) {}));
  }

  void _startRunIfNeeded() {
    if (_runState == _RunState.running || _board.sequence.isEmpty) return;
    _runState = _RunState.running;
    _runClock.start();
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  }

  void _tick() {
    if (!mounted || _runState != _RunState.running) return;

    // Measure time at the tap as well as on refresh. Missed frames must
    // never extend a countdown, and a penalty must be added exactly once.
    final elapsed = _effectiveElapsedMs;
    _displayTime.value = _mode.isTimed
        ? math.max(0, _sessionDurationMs - elapsed)
        : elapsed;
    if (_mode.isTimed && _displayTime.value == 0) _finishTimedRun();
  }

  void _finishTimedRun() {
    _ticker?.cancel();
    _ticker = null;
    _runClock.stop();

    if (_mode == SchultePlayMode.jump) {
      final candidate = SchulteJumpBestRecord(
        score: _jumpScore,
        rounds: _jumpBoards,
      );
      final current = _bestJumpRecordByKey[_recordKey];

      setState(() {
        _runState = _RunState.jumpEnded;
        if (candidate.isBetterThan(current)) {
          _bestJumpRecordByKey = <String, SchulteJumpBestRecord>{
            ..._bestJumpRecordByKey,
            _recordKey: candidate,
          };
        }
      });
    } else {
      setState(() {
        _runState = _RunState.timeout;
      });
    }

    _persist();
  }

  void _recordBestTime(int milliseconds) {
    final current = _bestTimeMsByKey[_recordKey];
    if (current != null && current <= milliseconds) return;

    _bestTimeMsByKey = <String, int>{
      ..._bestTimeMsByKey,
      _recordKey: milliseconds,
    };
    _persist();
  }

  void _handleWrongTap() {
    _safeHaptic(HapticFeedback.mediumImpact);
    setState(() {
      _mistakes += 1;
      if (_wrongTapPenaltyEnabled && _runState == _RunState.running) {
        if (_mode == SchultePlayMode.jump) {
          _jumpScore = math.max(0, _jumpScore - 1);
        } else {
          _penaltyMs += 1000;
        }
      }
    });

    _tick();
  }

  void _tapCell(SchulteBoardCell cell) {
    _tick();
    if (_isRunFinished) return;
    if (_clearedSlots.contains(cell.slotIndex) || _nextTarget == null) return;
    if (cell.token != _nextTarget) {
      _handleWrongTap();
      return;
    }

    setState(() {
      _startRunIfNeeded();
      _safeHaptic(HapticFeedback.selectionClick);
      _clearedSlots = <int>{..._clearedSlots, cell.slotIndex};
      _nextIndex += 1;
      if (_mode == SchultePlayMode.jump) {
        _jumpScore += 1;
      }
    });

    if (_nextIndex < _board.sequence.length) return;

    if (_mode == SchultePlayMode.jump) {
      setState(() {
        _jumpBoards += 1;
        _board = _makeBoard();
        _clearedSlots = <int>{};
        _nextIndex = 0;
      });
      return;
    }

    _ticker?.cancel();
    _ticker = null;
    _runClock.stop();
    final elapsed = _effectiveElapsedMs;
    _displayTime.value = _mode.isTimed
        ? math.max(0, _sessionDurationMs - elapsed)
        : elapsed;
    setState(() => _runState = _RunState.cleared);
    _recordBestTime(elapsed);
  }

  void _clearCurrentRecord() {
    setState(() {
      final times = Map<String, int>.from(_bestTimeMsByKey);
      final jumps = Map<String, SchulteJumpBestRecord>.from(
        _bestJumpRecordByKey,
      );
      times.remove(_recordKey);
      jumps.remove(_recordKey);
      _bestTimeMsByKey = times;
      _bestJumpRecordByKey = jumps;
    });
    _persist();
  }

  void _clearAllRecords() {
    setState(() {
      _bestTimeMsByKey = <String, int>{};
      _bestJumpRecordByKey = <String, SchulteJumpBestRecord>{};
    });
    _persist();
  }

  Set<int> _highlightedSlots() {
    if (!_highlightNextTarget || _nextTarget == null) return const <int>{};
    return _board.cells
        .where(
          (cell) =>
              !_clearedSlots.contains(cell.slotIndex) &&
              cell.token == _nextTarget,
        )
        .map((cell) => cell.slotIndex)
        .toSet();
  }

  _SchulteContentStats _contentStats() {
    final total = _allCustomTokens;
    final visible = _visibleCustomTokens;
    final effective = visible.isEmpty ? total : visible;
    final counts = <String, int>{};

    for (final token in effective) {
      counts[token] = (counts[token] ?? 0) + 1;
    }

    return (
      total: total.length,
      visible: effective.length,
      unique: counts.length,
      duplicateKinds: counts.values.where((value) => value > 1).length,
      hidden: math.max(0, total.length - effective.length),
      boardSize: _sourceMode == SchulteSourceMode.custom
          ? resolveSchulteCustomBoardSize(
              tokenCount: effective.length,
              shape: _shape,
            )
          : _boardSize,
    );
  }

  String _memoryHint() {
    final tokens = _visibleCustomTokens;
    if (tokens.isEmpty) return '';

    final chunk = _splitMode == SchulteContentSplitMode.word ? 3 : 4;
    final joiner = _splitMode == SchulteContentSplitMode.word ? ' / ' : '';
    final groups = <String>[];

    for (var i = 0; i < tokens.length && groups.length < 6; i += chunk) {
      groups.add(tokens.skip(i).take(chunk).join(joiner));
    }

    final consumed = groups.length * chunk;
    return '${groups.join('   ')}${tokens.length > consumed ? ' ...' : ''}';
  }

  String _modeLabel(SchultePlayMode mode) => switch (mode) {
    SchultePlayMode.timer => _i18n.t(
      'toolbox.mindTools.schulte.timer.25ccf87e',
    ),
    SchultePlayMode.countdown => _i18n.t(
      'toolbox.mindTools.schulte.countdown.002ef82e',
    ),
    SchultePlayMode.jump => _i18n.t('toolbox.mindTools.schulte.jump.a6efc3b2'),
  };

  String _shapeLabel(SchulteBoardShape shape) => switch (shape) {
    SchulteBoardShape.square => _i18n.t(
      'toolbox.mindTools.schulte.square.48ff8d49',
    ),
    SchulteBoardShape.triangle => _i18n.t(
      'toolbox.mindTools.schulte.triangle.c68c4760',
    ),
    SchulteBoardShape.cross => _i18n.t(
      'toolbox.mindTools.schulte.cross.1f1e4596',
    ),
    SchulteBoardShape.diamond => _i18n.t(
      'toolbox.mindTools.schulte.diamond.099db43a',
    ),
    SchulteBoardShape.ring => _i18n.t(
      'toolbox.mindTools.schulte.ring.9ed71cf8',
    ),
  };

  String _sourceLabel(SchulteSourceMode sourceMode) => switch (sourceMode) {
    SchulteSourceMode.numbers => _i18n.t(
      'toolbox.mindTools.schulte.number_sequence.f685d26f',
    ),
    SchulteSourceMode.custom => _i18n.t(
      'toolbox.mindTools.schulte.custom_content.9dd3c9c7',
    ),
  };

  String _splitModeLabel(SchulteContentSplitMode splitMode) =>
      switch (splitMode) {
        SchulteContentSplitMode.character => _i18n.t(
          'toolbox.mindTools.schulte.character_split.4a543a3e',
        ),
        SchulteContentSplitMode.word => _i18n.t(
          'toolbox.mindTools.schulte.word_split.aeae37ff',
        ),
      };

  String _statusTitle() {
    if (_sourceMode == SchulteSourceMode.custom && _board.sequence.isEmpty) {
      return _i18n.t(
        'toolbox.mindTools.schulte.enter_training_content.6a21ad2f',
      );
    }

    return switch (_runState) {
      _RunState.idle => _i18n.t('toolbox.mindTools.schulte.ready.78951216'),
      _RunState.running => switch (_mode) {
        SchultePlayMode.timer => _i18n.t(
          'toolbox.mindTools.schulte.training_in_progress.2475dcfc',
        ),
        SchultePlayMode.countdown => _i18n.t(
          'toolbox.mindTools.schulte.timed_session_in_progress.3b316f8a',
        ),
        SchultePlayMode.jump => _i18n.t(
          'toolbox.mindTools.schulte.continuous_jump_session.0c340b29',
        ),
      },
      _RunState.cleared => _i18n.t(
        'toolbox.mindTools.schulte.round_complete.5f66451a',
      ),
      _RunState.timeout => _i18n.t(
        'toolbox.mindTools.schulte.time_limit_reached.0b5e4c20',
      ),
      _RunState.jumpEnded => _i18n.t(
        'toolbox.mindTools.schulte.jump_session_complete.ab84deee',
      ),
    };
  }

  String _statusBody() {
    if (_sourceMode == SchulteSourceMode.custom && _board.sequence.isEmpty) {
      return _i18n.t(
        'toolbox.mindTools.schulte.enter_or_paste_custom_text_the_grid.e0f81386',
      );
    }

    if (_runState == _RunState.cleared) {
      return _i18n.t(
        'toolbox.mindTools.schulte.completion_time_value.892afec0',
        params: <String, Object?>{
          'elapsedMs': _formatDuration(_effectiveElapsedMs),
        },
      );
    }

    if (_runState == _RunState.timeout) {
      return _i18n.t(
        'toolbox.mindTools.schulte.the_round_was_not_completed_within_the.1937a2ca',
      );
    }

    if (_runState == _RunState.jumpEnded) {
      return _i18n.t(
        'toolbox.mindTools.schulte.session_result_value_correct_taps_across_value.13f3ac25',
        params: <String, Object?>{
          'jumpScore': _jumpScore,
          'jumpBoards': _jumpBoards,
        },
      );
    }

    if (_nextTarget != null) {
      return _i18n.t(
        'toolbox.mindTools.schulte.current_target_value.18f87cdf',
        params: <String, Object?>{'nextTarget': _nextTarget},
      );
    }

    return switch (_mode) {
      SchultePlayMode.timer => _i18n.t(
        'toolbox.mindTools.schulte.timing_begins_on_the_first_correct_tap.ffbf1fae',
      ),
      SchultePlayMode.countdown => _i18n.t(
        'toolbox.mindTools.schulte.the_countdown_starts_on_the_first_correct.52464731',
      ),
      SchultePlayMode.jump => _i18n.t(
        'toolbox.mindTools.schulte.the_jump_session_starts_on_the_first.2250b707',
      ),
    };
  }

  String _formatDuration(int milliseconds) {
    final safe = math.max(0, milliseconds);
    final minutes = safe ~/ 60000;
    final seconds = (safe % 60000) ~/ 1000;
    final tenths = (safe % 1000) ~/ 100;

    if (minutes > 0) {
      return '$minutes:${seconds.toString().padLeft(2, '0')}.$tenths';
    }
    return '$seconds.$tenths s';
  }

  String _bestValue() {
    if (_mode == SchultePlayMode.jump) {
      final record = _bestJumpRecordByKey[_recordKey];
      return record == null ? '--' : '${record.score}';
    }

    final best = _bestTimeMsByKey[_recordKey];
    return best == null ? '--' : _formatDuration(best);
  }

  String _bestDescription() {
    if (_mode == SchultePlayMode.jump) {
      final record = _bestJumpRecordByKey[_recordKey];
      if (record == null) {
        return _i18n.t(
          'toolbox.mindTools.schulte.no_record_is_available_for_the_current.46438f53',
        );
      }
      return _i18n.t(
        'toolbox.mindTools.schulte.best_result_value_correct_taps_across_value.ac7232e6',
        params: <String, Object?>{
          'score': record.score,
          'rounds': record.rounds,
        },
      );
    }

    final best = _bestTimeMsByKey[_recordKey];
    if (best == null) {
      return _i18n.t(
        'toolbox.mindTools.schulte.no_record_is_available_for_the_current.46438f53',
      );
    }

    return _i18n.t(
      'toolbox.mindTools.schulte.best_completion_time_value.3fdbb7fa',
      params: <String, Object?>{'best': _formatDuration(best)},
    );
  }

  String _modePanelSummary() {
    final duration = switch (_mode) {
      SchultePlayMode.timer => '',
      SchultePlayMode.countdown => ' / ${_countdownSeconds}s',
      SchultePlayMode.jump => ' / ${_jumpSeconds}s',
    };
    return '${_modeLabel(_mode)} / $_resolvedBoardSize x $_resolvedBoardSize / ${_shapeLabel(_shape)}$duration';
  }

  String _contentPanelSummary(_SchulteContentStats stats) {
    if (_sourceMode == SchulteSourceMode.numbers) {
      return _i18n.t(
        'toolbox.mindTools.schulte.number_sequence_value_targets.cf761ec7',
        params: <String, Object?>{'sequence': _board.sequence.length},
      );
    }
    if (stats.total == 0) {
      return _i18n.t('toolbox.mindTools.schulte.custom_content_empty.8e428b33');
    }
    return _i18n.t(
      'toolbox.mindTools.schulte.custom_content_value_value_items_in_use.7d4c9d5b',
      params: <String, Object?>{'visible': stats.visible, 'total': stats.total},
    );
  }

  String _assistPanelSummary() {
    final cue = _highlightNextTarget
        ? _i18n.t('toolbox.mindTools.schulte.target_cue_on.b265fe57')
        : _i18n.t('toolbox.mindTools.schulte.target_cue_off.172f81de');
    return '$cue / ${_i18n.t('toolbox.mindTools.schulte.best.4a16ee59')}: ${_bestValue()}';
  }

  @override
  Widget build(BuildContext context) {
    final stats = _contentStats();
    final hint = _memoryHint();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _buildOverview(),
        const SizedBox(height: 12),
        _buildBoard(),
        const SizedBox(height: 12),
        _buildTrainingPanel(),
        const SizedBox(height: 14),
        _FoldPanel(
          toggleKey: const Key('schulte-panel-mode-toggle'),
          title: _i18n.t('toolbox.mindTools.schulte.mode_and_board.c18e0392'),
          subtitle: _i18n.t(
            'toolbox.mindTools.schulte.configure_the_training_mode_board_size_and.803b8ef0',
          ),
          summary: _modePanelSummary(),
          expanded: _modePanelExpanded,
          onToggle: () {
            setState(() {
              _modePanelExpanded = !_modePanelExpanded;
            });
          },
          child: _buildModePanel(),
        ),
        const SizedBox(height: 14),
        _FoldPanel(
          toggleKey: const Key('schulte-panel-content-toggle'),
          title: _i18n.t('toolbox.mindTools.schulte.content.69486526'),
          subtitle: _i18n.t(
            'toolbox.mindTools.schulte.switch_between_number_and_custom_content_and.234802cf',
          ),
          summary: _contentPanelSummary(stats),
          expanded: _contentPanelExpanded,
          onToggle: () {
            setState(() {
              _contentPanelExpanded = !_contentPanelExpanded;
            });
          },
          child: _buildContentPanel(stats),
        ),
        const SizedBox(height: 14),
        _FoldPanel(
          toggleKey: const Key('schulte-panel-assist-toggle'),
          title: _i18n.t(
            'toolbox.mindTools.schulte.assist_and_records.9f675a0a',
          ),
          subtitle: _i18n.t(
            'toolbox.mindTools.schulte.manage_guidance_cues_haptics_and_performance_records.8aa954f0',
          ),
          summary: _assistPanelSummary(),
          expanded: _assistPanelExpanded,
          onToggle: () {
            setState(() {
              _assistPanelExpanded = !_assistPanelExpanded;
            });
          },
          child: _buildAssistPanel(hint),
        ),
      ],
    );
  }
}

part of 'toolbox_human_tests.dart';

class _BimanualStage extends StatelessWidget {
  const _BimanualStage({
    required this.serial,
    required this.cue,
    required this.running,
    required this.done,
    required this.lastCorrect,
    required this.leftHeld,
    required this.rightHeld,
    required this.firstSyncLane,
    required this.modeLabel,
    required this.instruction,
    required this.ruleLabel,
    required this.laneLabel,
    required this.syncWindowMs,
    required this.onTapLeft,
    required this.onTapRight,
    required this.onHoldLeft,
    required this.onHoldRight,
    required this.laneAccent,
  });

  final int serial;
  final _BimanualCue? cue;
  final bool running;
  final bool done;
  final bool? lastCorrect;
  final bool leftHeld;
  final bool rightHeld;
  final _BimanualLane? firstSyncLane;
  final String modeLabel;
  final String instruction;
  final String ruleLabel;
  final String laneLabel;
  final int syncWindowMs;
  final VoidCallback onTapLeft;
  final VoidCallback onTapRight;
  final ValueChanged<bool> onHoldLeft;
  final ValueChanged<bool> onHoldRight;
  final Color Function(_BimanualLane lane) laneAccent;

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(Localizations.localeOf(context).languageCode);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final activeLane = cue?.lane;
    final accent = cue == null
        ? _BimanualCoordinationGameState._accent
        : laneAccent(cue!.lane);
    final feedbackText = lastCorrect == null
        ? i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.awaiting_input_75ae4b',
          )
        : lastCorrect!
        ? i18n.t('inline.ui.pages.toolbox_human_tests_aim.hit_bb8a95')
        : i18n.t('inline.ui.pages.toolbox_human_tests_bimanual.miss_7876fa');
    final feedbackColor = lastCorrect == false
        ? _BimanualCoordinationGameState._dangerAccent
        : accent;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: <Widget>[
            _HumanPill(text: modeLabel, accent: accent),
            _HumanPill(text: ruleLabel, accent: accent),
            _HumanPill(text: laneLabel, accent: accent),
            _HumanPill(
              text: i18n.t(
                'inline.ui.pages.toolbox_human_tests_bimanual.sync_window_ms',
                params: <String, Object?>{'ms': '$syncWindowMs'},
              ),
              accent: colorScheme.primary,
            ),
          ],
        ),
        const SizedBox(height: 12),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: Container(
            key: ValueKey<int>(serial),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  accent.withValues(alpha: 0.16),
                  colorScheme.surfaceContainerLowest,
                ],
              ),
              border: Border.all(color: accent.withValues(alpha: 0.28)),
            ),
            child: Column(
              children: <Widget>[
                Icon(
                  cue?.rule == _BimanualRule.decoy
                      ? Icons.block_rounded
                      : cue?.rule == _BimanualRule.hold
                      ? Icons.touch_app_rounded
                      : cue?.rule == _BimanualRule.mirror
                      ? Icons.compare_arrows_rounded
                      : Icons.ads_click_rounded,
                  color: accent,
                  size: 38,
                ),
                const SizedBox(height: 8),
                Text(
                  instruction,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w900,
                    height: 1.16,
                  ),
                ),
                const SizedBox(height: 10),
                _HumanPill(text: feedbackText, accent: feedbackColor),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(
              child: _BimanualPad(
                label: i18n.t('toolbox.breathing.left'),
                subtitle: firstSyncLane == _BimanualLane.left
                    ? i18n.t(
                        'inline.ui.pages.toolbox_human_tests_bimanual.first_strike_2ce009',
                      )
                    : i18n.t(
                        'inline.ui.pages.toolbox_human_tests_bimanual.blue_pad_d54971',
                      ),
                icon: Icons.arrow_back_rounded,
                accent: _BimanualCoordinationGameState._leftAccent,
                active:
                    running &&
                    (activeLane == _BimanualLane.left ||
                        activeLane == _BimanualLane.both),
                warning:
                    running &&
                    cue?.rule == _BimanualRule.decoy &&
                    activeLane == _BimanualLane.left,
                held: leftHeld,
                enabled: running,
                onTap: onTapLeft,
                onHoldChanged: onHoldLeft,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _BimanualPad(
                label: i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.right_00d88b',
                ),
                subtitle: firstSyncLane == _BimanualLane.right
                    ? i18n.t(
                        'inline.ui.pages.toolbox_human_tests_bimanual.first_strike_2ce009',
                      )
                    : i18n.t(
                        'inline.ui.pages.toolbox_human_tests_bimanual.gold_pad_b5ebea',
                      ),
                icon: Icons.arrow_forward_rounded,
                accent: _BimanualCoordinationGameState._rightAccent,
                active:
                    running &&
                    (activeLane == _BimanualLane.right ||
                        activeLane == _BimanualLane.both),
                warning:
                    running &&
                    cue?.rule == _BimanualRule.decoy &&
                    activeLane == _BimanualLane.right,
                held: rightHeld,
                enabled: running,
                onTap: onTapRight,
                onHoldChanged: onHoldRight,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _BimanualPad extends StatefulWidget {
  const _BimanualPad({
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.accent,
    required this.active,
    required this.warning,
    required this.held,
    required this.enabled,
    required this.onTap,
    required this.onHoldChanged,
  });

  final String label;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final bool active;
  final bool warning;
  final bool held;
  final bool enabled;
  final VoidCallback onTap;
  final ValueChanged<bool> onHoldChanged;

  @override
  State<_BimanualPad> createState() => _BimanualPadState();
}

class _BimanualPadState extends State<_BimanualPad> {
  int? _activePointer;
  bool _tapCandidate = false;

  void _handlePointerDown(PointerDownEvent event) {
    if (!widget.enabled || _activePointer != null) {
      return;
    }
    _activePointer = event.pointer;
    _tapCandidate = true;
    widget.onHoldChanged(true);
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointer) {
      return;
    }
    if (event.localDelta.distance > 12) {
      _tapCandidate = false;
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (event.pointer != _activePointer) {
      return;
    }
    final shouldTap = _tapCandidate && widget.enabled;
    _release();
    if (shouldTap) {
      widget.onTap();
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) {
      return;
    }
    _release();
  }

  void _release() {
    _activePointer = null;
    _tapCandidate = false;
    widget.onHoldChanged(false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final accent = widget.warning
        ? _BimanualCoordinationGameState._dangerAccent
        : widget.accent;
    final highlighted = widget.active || widget.held || widget.warning;
    return _HumanPointerDragBoundary(
      onPointerDown: _handlePointerDown,
      onPointerMove: _handlePointerMove,
      onPointerUp: _handlePointerUp,
      onPointerCancel: _handlePointerCancel,
      enabled: widget.enabled,
      child: AnimatedScale(
        scale: widget.held ? 0.97 : 1,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          constraints: const BoxConstraints(minHeight: 176),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[
                highlighted
                    ? accent.withValues(alpha: 0.24)
                    : colorScheme.surfaceContainerHighest.withValues(
                        alpha: 0.42,
                      ),
                colorScheme.surface,
              ],
            ),
            border: Border.all(
              color: highlighted
                  ? accent.withValues(alpha: 0.62)
                  : colorScheme.outlineVariant,
              width: highlighted ? 2 : 1,
            ),
            boxShadow: highlighted
                ? <BoxShadow>[
                    BoxShadow(
                      color: accent.withValues(alpha: 0.14),
                      blurRadius: 18,
                      offset: const Offset(0, 9),
                    ),
                  ]
                : const <BoxShadow>[],
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(widget.icon, size: 42, color: accent),
              const SizedBox(height: 10),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  widget.label,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.warning ? 'Trap' : widget.subtitle,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: double.infinity,
                height: 8,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: accent.withValues(alpha: widget.held ? 0.70 : 0.16),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BimanualRecentPanel extends StatelessWidget {
  const _BimanualRecentPanel({required this.records, required this.i18n});

  final List<_BimanualRoundRecord> records;
  final AppI18n i18n;

  @override
  Widget build(BuildContext context) {
    final recent = records.length <= 8
        ? records
        : records.sublist(records.length - 8);
    final theme = Theme.of(context);
    return _HumanPanel(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            i18n.t(
              'inline.ui.pages.toolbox_human_tests_bimanual.recent_rhythm_48e25b',
            ),
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: recent
                .map(
                  (record) => _HumanPill(
                    text:
                        '${record.correct ? '+' : '-'}${record.scoreDelta.abs()}',
                    accent: record.correct
                        ? _BimanualCoordinationGameState._accent
                        : _BimanualCoordinationGameState._dangerAccent,
                  ),
                )
                .toList(growable: false),
          ),
        ],
      ),
    );
  }
}

class _BimanualReportDialog extends StatelessWidget {
  const _BimanualReportDialog({
    required this.i18n,
    required this.mode,
    required this.records,
    required this.score,
    required this.bestCombo,
    required this.mistakes,
    required this.leftHits,
    required this.rightHits,
    required this.averageMs,
    required this.averageSyncGap,
    required this.accuracy,
  });

  final AppI18n i18n;
  final String mode;
  final List<_BimanualRoundRecord> records;
  final int score;
  final int bestCombo;
  final int mistakes;
  final int leftHits;
  final int rightHits;
  final int averageMs;
  final int averageSyncGap;
  final double accuracy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = score >= records.length * 14 && accuracy >= 0.9
        ? i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.two_hand_flow_c88ca9',
          )
        : accuracy < 0.7
        ? i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.slow_down_first_b362f4',
          )
        : i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.rhythm_forming_076f9c',
          );
    return _HumanDialog(
      title: Text(
        i18n.t(
          'inline.ui.pages.toolbox_human_tests_bimanual.bimanual_report_0b0588',
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _HumanMetricWrap(
            metrics: <(String, String)>[
              (i18n.t('noteTitle'), title),
              (i18n.t('toolbox.sound.piano.mode'), mode),
              (i18n.t('inline.plan295.life.score.e58eff17f23d'), '$score'),
              (
                i18n.t('inline.ui.pages.practice_review_page.accuracy_8cf5a1'),
                '${(accuracy * 100).round()}%',
              ),
              (
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_action.best_combo_65a7d7',
                ),
                '$bestCombo',
              ),
              (
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.mistakes_ea8156',
                ),
                '$mistakes',
              ),
              (
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.avg_reaction_2a9cf7',
                ),
                averageMs == 0 ? '-' : _formatMilliseconds(averageMs),
              ),
              (
                i18n.t(
                  'inline.ui.pages.toolbox_human_tests_bimanual.sync_gap_27741d',
                ),
                averageSyncGap == 0 ? '-' : _formatMilliseconds(averageSyncGap),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _HumanPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  i18n.t(
                    'inline.ui.pages.toolbox_human_tests_bimanual.hand_load_78901d',
                  ),
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                _BimanualLoadBar(
                  leftHits: leftHits,
                  rightHits: rightHits,
                  i18n: i18n,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _HumanPanel(
            child: Text(
              mistakes > records.length * 0.25
                  ? i18n.t(
                      'inline.ui.pages.toolbox_human_tests_bimanual.lower_the_pace_first_practice_ignoring_trap_cues_and_lan_c9a7ac',
                    )
                  : i18n.t(
                      'inline.ui.pages.toolbox_human_tests_bimanual.performance_is_stable_raise_the_pace_or_switch_to_split_be849a',
                    ),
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

class _BimanualLoadBar extends StatelessWidget {
  const _BimanualLoadBar({
    required this.leftHits,
    required this.rightHits,
    required this.i18n,
  });

  final int leftHits;
  final int rightHits;
  final AppI18n i18n;

  @override
  Widget build(BuildContext context) {
    final total = math.max(1, leftHits + rightHits);
    final leftRatio = leftHits / total;
    final rightRatio = rightHits / total;
    final theme = Theme.of(context);
    return Column(
      children: <Widget>[
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            height: 12,
            child: Row(
              children: <Widget>[
                Expanded(
                  flex: (leftRatio * 100).round().clamp(1, 99),
                  child: const ColoredBox(
                    color: _BimanualCoordinationGameState._leftAccent,
                  ),
                ),
                Expanded(
                  flex: (rightRatio * 100).round().clamp(1, 99),
                  child: const ColoredBox(
                    color: _BimanualCoordinationGameState._rightAccent,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '${i18n.t('toolbox.breathing.left')} $leftHits',
                style: theme.textTheme.labelMedium,
              ),
            ),
            Text(
              '${i18n.t('inline.ui.pages.toolbox_human_tests_bimanual.right_00d88b')} $rightHits',
              style: theme.textTheme.labelMedium,
            ),
          ],
        ),
      ],
    );
  }
}

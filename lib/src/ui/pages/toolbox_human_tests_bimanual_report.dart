part of 'toolbox_human_tests.dart';

class _BrainSplitRoundLine extends StatelessWidget {
  const _BrainSplitRoundLine({
    required this.record,
    required this.i18n,
    required this.index,
  });
  final _BrainSplitRoundRecord record;
  final AppI18n i18n;
  final int index;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plan = record.plan;
    final delta = record.scoreDelta;
    Widget row(_BrainSplitTaskSpec spec, _BrainSplitLaneResult result) {
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(
          children: [
            Icon(
              result.success
                  ? Icons.check_circle_outline_rounded
                  : Icons.cancel_outlined,
              size: 18,
              color: result.success
                  ? theme.colorScheme.primary
                  : theme.colorScheme.error,
            ),
            const SizedBox(width: 6),
            Expanded(flex: 3, child: Text(spec.title)),
            const SizedBox(width: 6),
            Expanded(
              flex: 2,
              child: Text(
                result.success
                    ? _formatSeconds(result.milliseconds / 1000)
                    : result.detail,
                textAlign: TextAlign.end,
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '#$index  ·  ${_formatSeconds(record.roundMilliseconds / 1000)}  ·  ${delta > 0 ? '+' : ''}$delta',
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        if (plan.leftActive) row(plan.left, record.left),
        if (plan.rightActive) row(plan.right, record.right),
      ],
    );
  }
}

class _BrainSplitRecentPanel extends StatelessWidget {
  const _BrainSplitRecentPanel({required this.records, required this.i18n});
  final List<_BrainSplitRoundRecord> records;
  final AppI18n i18n;

  @override
  Widget build(BuildContext context) {
    return _HumanPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            i18n.t(
              'inline.ui.pages.toolbox_human_tests_bimanual.recent_rounds_520a3c',
            ),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (
            var index = records.length - 1;
            index >= math.max(0, records.length - 8);
            index--
          ) ...[
            const Divider(height: 18),
            _BrainSplitRoundLine(
              index: index + 1,
              record: records[index],
              i18n: i18n,
            ),
          ],
        ],
      ),
    );
  }
}

class _BrainSplitReportDialog extends StatelessWidget {
  const _BrainSplitReportDialog({
    required this.i18n,
    required this.records,
    required this.score,
    required this.bestCombo,
    required this.mistakes,
    required this.leftWins,
    required this.rightWins,
    required this.averageMs,
    required this.averageSyncGap,
    required this.accuracy,
  });

  final AppI18n i18n;
  final List<_BrainSplitRoundRecord> records;
  final int score;
  final int bestCombo;
  final int mistakes;
  final int leftWins;
  final int rightWins;
  final int averageMs;
  final int averageSyncGap;
  final double accuracy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final left = records.where((entry) => entry.plan.leftActive).toList();
    final right = records.where((entry) => entry.plan.rightActive).toList();
    final pairs = records
        .where((entry) => entry.plan.activeLaneCount == 2)
        .toList();
    final completed = pairs
        .where((entry) => entry.left.success && entry.right.success)
        .toList();
    final synced = completed
        .where((entry) => entry.syncGapMs <= entry.plan.syncWindowMs)
        .length;
    final advice = accuracy < .7
        ? i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.lower_the_pace_first_practice_isolated_left_right_finish_1f5dbe',
          )
        : completed.isNotEmpty && synced * 2 < completed.length
        ? i18n.t('toolbox.human.bimanual.sync_tip')
        : i18n.t(
            'inline.ui.pages.toolbox_human_tests_bimanual.performance_is_stable_raise_the_pace_or_switch_to_a_toug_b0ff11',
          );
    return _HumanDialog(
      title: Text(
        i18n.t(
          'inline.ui.pages.toolbox_human_tests_bimanual.bimanual_report_0b0588',
        ),
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _HumanMetricWrap(
            metrics: [
              (i18n.t('inline.plan295.life.score.e58eff17f23d'), '$score'),
              (
                i18n.t('inline.ui.pages.practice_review_page.accuracy_8cf5a1'),
                '${(accuracy * 100).round()}%',
              ),
              (
                i18n.t('inline.plan294.breathing.rounds_06b0afec'),
                '${records.length}',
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
              if (averageMs > 0)
                (
                  i18n.t(
                    'inline.ui.pages.toolbox_human_tests_bimanual.avg_lane_time_b43435',
                  ),
                  _formatSeconds(averageMs / 1000),
                ),
            ],
          ),
          const SizedBox(height: 12),
          _HumanPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (left.isNotEmpty)
                  _HandPerformance(
                    label: i18n.t(
                      'inline.ui.pages.toolbox_human_tests_bimanual.left_hand_34e2e2',
                    ),
                    hits: leftWins,
                    attempts: left.length,
                    color: BimanualCoordinationTestPage._leftAccent,
                  ),
                if (right.isNotEmpty)
                  _HandPerformance(
                    label: i18n.t(
                      'inline.ui.pages.toolbox_human_tests_bimanual.right_hand_b18dc8',
                    ),
                    hits: rightWins,
                    attempts: right.length,
                    color: BimanualCoordinationTestPage._rightAccent,
                  ),
                if (pairs.isNotEmpty)
                  _HandPerformance(
                    label: i18n.t('toolbox.human.bimanual.in_sync'),
                    hits: synced,
                    attempts: pairs.length,
                    color: theme.colorScheme.primary,
                  ),
                if (completed.isNotEmpty)
                  Text(
                    '${i18n.t("inline.ui.pages.toolbox_human_tests_bimanual.sync_gap_27741d")}  ${_formatMilliseconds(averageSyncGap)}',
                  ),
                const SizedBox(height: 6),
                Text(
                  advice,
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.35),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _BrainSplitRecentPanel(records: records, i18n: i18n),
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

class _HandPerformance extends StatelessWidget {
  const _HandPerformance({
    required this.label,
    required this.hits,
    required this.attempts,
    required this.color,
  });
  final String label;
  final int hits;
  final int attempts;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(label, style: Theme.of(context).textTheme.titleSmall),
            ),
            Text('$hits/$attempts'),
          ],
        ),
        const SizedBox(height: 4),
        LinearProgressIndicator(
          value: hits / attempts,
          semanticsLabel: label,
          minHeight: 7,
          color: color,
          borderRadius: BorderRadius.circular(6),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

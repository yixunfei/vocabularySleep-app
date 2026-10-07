import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/learning_goal.dart';
import '../../services/learning/learning_progress_service.dart';
import 'learning_goal_setup_sheet.dart';

/// 学习目标与进度卡片（PLAN_469）。
///
/// 空目标态显示引导按钮；有目标时显示完成度进度条、连续天数、今日到期
/// 与词道分布。复用练习页既有 Card/titleLarge/bodySmall/badge 设计语言。
class PracticeLearningGoalCard extends StatelessWidget {
  const PracticeLearningGoalCard({
    super.key,
    required this.i18n,
    required this.goal,
    required this.report,
    required this.dailyNewTarget,
    required this.onSaveGoal,
    required this.onClearGoal,
  });

  final AppI18n i18n;
  final LearningGoal? goal;
  final LearningProgressReport report;
  final int dailyNewTarget;
  final ValueChanged<LearningGoal> onSaveGoal;
  final VoidCallback onClearGoal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currentGoal = goal;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    i18n.t('practice.learning.card_title'),
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                if (currentGoal != null)
                  TextButton.icon(
                    onPressed: () =>
                        _openWizard(context, existing: currentGoal),
                    icon: const Icon(Icons.tune_rounded, size: 18),
                    label: Text(i18n.t('practice.learning.edit_goal_action')),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (currentGoal == null)
              _buildEmptyState(context, theme)
            else
              _buildGoalState(context, theme, currentGoal),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          i18n.t('practice.learning.no_goal_message'),
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: () => _openWizard(context),
          icon: const Icon(Icons.flag_rounded),
          label: Text(i18n.t('practice.learning.set_goal_action')),
        ),
      ],
    );
  }

  Widget _buildGoalState(
    BuildContext context,
    ThemeData theme,
    LearningGoal goal,
  ) {
    final mastered = report.masteredTowardGoal;
    final ratio = goal.completionRatio(mastered);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          i18n.t(
            'practice.learning.goal_progress_label',
            params: <String, Object?>{
              'mastered': mastered,
              'target': goal.targetWordCount,
            },
          ),
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: ratio,
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: <Widget>[
            _StatBadge(
              icon: Icons.local_fire_department_rounded,
              value: '${report.currentStreakDays}',
              label: i18n.t('practice.learning.streak_label'),
            ),
            _StatBadge(
              icon: Icons.event_available_rounded,
              value: '${report.dueToday}',
              label: i18n.t('practice.learning.due_today_label'),
            ),
            _StatBadge(
              icon: Icons.fiber_new_rounded,
              value: '$dailyNewTarget',
              label: i18n.t('practice.learning.daily_new_label'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _LaneSummary(i18n: i18n, report: report),
      ],
    );
  }

  Future<void> _openWizard(
    BuildContext context, {
    LearningGoal? existing,
  }) async {
    final result = await showModalBottomSheet<LearningGoal>(
      context: context,
      isScrollControlled: true,
      builder: (_) => LearningGoalSetupSheet(i18n: i18n, existing: existing),
    );
    if (result != null) {
      onSaveGoal(result);
    }
  }
}

class _StatBadge extends StatelessWidget {
  const _StatBadge({
    required this.icon,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(minWidth: 108, minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(value, style: theme.textTheme.titleMedium),
                Text(label, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LaneSummary extends StatelessWidget {
  const _LaneSummary({required this.i18n, required this.report});

  final AppI18n i18n;
  final LearningProgressReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lanes = report.laneDistribution;
    final parts = <String>[
      '${i18n.t('practice.learning.lane_new')} ${lanes.newCount}',
      '${i18n.t('practice.learning.lane_learning')} ${lanes.learningCount}',
      '${i18n.t('practice.learning.lane_familiar')} ${lanes.familiarCount}',
      '${i18n.t('practice.learning.lane_mastered')} ${lanes.masteredCount}',
    ];
    return Text(parts.join(' · '), style: theme.textTheme.bodySmall);
  }
}

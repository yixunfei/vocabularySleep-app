import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/learning_goal.dart';

/// 3 步学习目标向导（PLAN_469）。
///
/// 词数 → 期限（天）→ 每日新词配额，逐步给默认值，可上一步/取消，
/// 最后一步显示摘要后保存。返回 `LearningGoal`（取消返回 null）。
class LearningGoalSetupSheet extends StatefulWidget {
  const LearningGoalSetupSheet({super.key, required this.i18n, this.existing});

  final AppI18n i18n;
  final LearningGoal? existing;

  @override
  State<LearningGoalSetupSheet> createState() => _LearningGoalSetupSheetState();
}

class _LearningGoalSetupSheetState extends State<LearningGoalSetupSheet> {
  int _step = 0;
  late int _target;
  late final int _initialDays;
  late int _days;
  late int _quota;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _target = existing?.targetWordCount ?? 600;
    _initialDays = existing == null
        ? 30
        : existing.remainingDays(DateTime.now()).clamp(1, 3650);
    _days = _initialDays;
    _quota = existing?.dailyNewQuota ?? 20;
  }

  AppI18n get i18n => widget.i18n;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              i18n.t('practice.learning.wizard_title'),
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            Text(_stepTitle(), style: theme.textTheme.bodyMedium),
            const SizedBox(height: 18),
            _buildStepBody(theme),
            const SizedBox(height: 18),
            _buildFooter(),
          ],
        ),
      ),
    );
  }

  String _stepTitle() {
    return switch (_step) {
      0 => i18n.t('practice.learning.wizard_step_target'),
      1 => i18n.t('practice.learning.wizard_step_deadline'),
      _ => i18n.t('practice.learning.wizard_step_quota'),
    };
  }

  Widget _buildStepBody(ThemeData theme) {
    switch (_step) {
      case 0:
        return _NumberStepField(
          key: const ValueKey<String>('goal_step_target'),
          initialValue: _target,
          min: 10,
          max: 100000,
          unit: i18n.t('practice.learning.word_count_unit'),
          onChanged: (value) => _target = value,
        );
      case 1:
        return _NumberStepField(
          key: const ValueKey<String>('goal_step_deadline'),
          initialValue: _days,
          min: 1,
          max: 3650,
          unit: i18n.t('practice.learning.days_unit'),
          onChanged: (value) => _days = value,
        );
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _NumberStepField(
              key: const ValueKey<String>('goal_step_quota'),
              initialValue: _quota,
              min: 1,
              max: 500,
              unit: i18n.t('practice.learning.word_count_unit'),
              onChanged: (value) => _quota = value,
            ),
            const SizedBox(height: 12),
            Text(
              i18n.t(
                'practice.learning.wizard_summary',
                params: <String, Object?>{
                  'target': _target,
                  'days': _days,
                  'quota': _quota,
                },
              ),
              style: theme.textTheme.bodySmall,
            ),
          ],
        );
    }
  }

  Widget _buildFooter() {
    final isLast = _step == 2;
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 10,
      runSpacing: 8,
      children: <Widget>[
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(i18n.t('practice.learning.wizard_cancel')),
        ),
        if (_step > 0)
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => setState(() => _step -= 1),
            child: Text(i18n.t('practice.learning.wizard_back')),
          ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: isLast ? _save : () => setState(() => _step += 1),
          child: Text(
            isLast
                ? i18n.t('practice.learning.wizard_save')
                : i18n.t('practice.learning.wizard_next'),
          ),
        ),
      ],
    );
  }

  void _save() {
    final now = DateTime.now();
    final existing = widget.existing;
    // Editing quotas or targets must not silently move an existing deadline.
    final preserveDeadline =
        existing != null &&
        existing.deadline.isAfter(now) &&
        _days == _initialDays;
    final goal = LearningGoal(
      targetWordCount: _target,
      deadline: preserveDeadline
          ? existing.deadline
          : now.add(Duration(days: _days)),
      createdAt: existing?.createdAt ?? now,
      dailyNewQuota: _quota,
      dailyReviewLimit: existing?.dailyReviewLimit ?? 100,
      scopeWordbookId: existing?.scopeWordbookId,
    );
    Navigator.of(context).pop(goal);
  }
}

class _NumberStepField extends StatefulWidget {
  const _NumberStepField({
    super.key,
    required this.initialValue,
    required this.min,
    required this.max,
    required this.unit,
    required this.onChanged,
  });

  final int initialValue;
  final int min;
  final int max;
  final String unit;
  final ValueChanged<int> onChanged;

  @override
  State<_NumberStepField> createState() => _NumberStepFieldState();
}

class _NumberStepFieldState extends State<_NumberStepField> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: '${widget.initialValue}');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: widget.key,
      controller: _controller,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        border: const OutlineInputBorder(),
        suffixText: widget.unit,
      ),
      onChanged: (raw) {
        final parsed = int.tryParse(raw.trim());
        if (parsed == null) return;
        final clamped = parsed.clamp(widget.min, widget.max);
        widget.onChanged(clamped);
      },
    );
  }
}

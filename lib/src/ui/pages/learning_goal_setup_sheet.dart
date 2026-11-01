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
  final _formKey = GlobalKey<FormState>();
  int _step = 0;
  late final int _initialDays;
  late final TextEditingController _targetController;
  late final TextEditingController _daysController;
  late final TextEditingController _quotaController;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _targetController = TextEditingController(
      text: '${existing?.targetWordCount ?? 600}',
    );
    _initialDays = existing == null
        ? 30
        : existing.remainingDays(DateTime.now()).clamp(1, 3650);
    _daysController = TextEditingController(text: '$_initialDays');
    _quotaController = TextEditingController(
      text: '${existing?.dailyNewQuota ?? 20}',
    );
  }

  @override
  void dispose() {
    _targetController.dispose();
    _daysController.dispose();
    _quotaController.dispose();
    super.dispose();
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
            Form(key: _formKey, child: _buildStepBody(theme)),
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
          i18n: i18n,
          controller: _targetController,
          min: 10,
          max: 100000,
          unit: i18n.t('practice.learning.word_count_unit'),
        );
      case 1:
        return _NumberStepField(
          key: const ValueKey<String>('goal_step_deadline'),
          i18n: i18n,
          controller: _daysController,
          min: 1,
          max: 3650,
          unit: i18n.t('practice.learning.days_unit'),
        );
      default:
        final quota = _parseGoalInteger(_quotaController.text, 1, 500);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _NumberStepField(
              key: const ValueKey<String>('goal_step_quota'),
              i18n: i18n,
              controller: _quotaController,
              min: 1,
              max: 500,
              unit: i18n.t('practice.learning.word_count_unit'),
              onChanged: () => setState(() {}),
            ),
            if (quota != null) ...[
              const SizedBox(height: 12),
              Text(
                i18n.t(
                  'practice.learning.wizard_summary',
                  params: <String, Object?>{
                    'target': _readNumber(_targetController),
                    'days': _readNumber(_daysController),
                    'quota': quota,
                  },
                ),
                style: theme.textTheme.bodySmall,
              ),
            ],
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
          onPressed: _advance,
          child: Text(
            isLast
                ? i18n.t('practice.learning.wizard_save')
                : i18n.t('practice.learning.wizard_next'),
          ),
        ),
      ],
    );
  }

  void _advance() {
    if (!_formKey.currentState!.validate()) return;
    if (_step == 2) {
      _save();
    } else {
      setState(() => _step += 1);
    }
  }

  int _readNumber(TextEditingController controller) =>
      int.parse(controller.text.trim(), radix: 10);

  void _save() {
    final now = DateTime.now();
    final existing = widget.existing;
    final days = _readNumber(_daysController);
    // Editing quotas or targets must not silently move an existing deadline.
    final preserveDeadline =
        existing != null &&
        existing.deadline.isAfter(now) &&
        days == _initialDays;
    final goal = LearningGoal(
      targetWordCount: _readNumber(_targetController),
      deadline: preserveDeadline
          ? existing.deadline
          : now.add(Duration(days: days)),
      createdAt: existing?.createdAt ?? now,
      dailyNewQuota: _readNumber(_quotaController),
      dailyReviewLimit: existing?.dailyReviewLimit ?? 100,
      scopeWordbookId: existing?.scopeWordbookId,
    );
    Navigator.of(context).pop(goal);
  }
}

int? _parseGoalInteger(String? raw, int min, int max) {
  final value = int.tryParse(raw?.trim() ?? '', radix: 10);
  return value != null && value >= min && value <= max ? value : null;
}

class _NumberStepField extends StatelessWidget {
  const _NumberStepField({
    super.key,
    required this.i18n,
    required this.controller,
    required this.min,
    required this.max,
    required this.unit,
    this.onChanged,
  });

  final AppI18n i18n;
  final TextEditingController controller;
  final int min;
  final int max;
  final String unit;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      keyboardType: TextInputType.number,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      decoration: InputDecoration(
        border: const OutlineInputBorder(),
        suffixText: unit,
        errorMaxLines: 4,
      ),
      validator: (raw) => _parseGoalInteger(raw, min, max) != null
          ? null
          : i18n.t(
              'practice.learning.wizard_integer_range_error',
              params: {'min': min, 'max': max},
            ),
      onChanged: (_) => onChanged?.call(),
    );
  }
}

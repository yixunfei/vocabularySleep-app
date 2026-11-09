import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/learning_goal.dart';
import '../../models/wordbook.dart';
import '../../services/learning/learning_progress_service.dart';
import 'learning_goal_advice_panel.dart';
import 'learning_goal_number_field.dart';
import 'learning_goal_plan_options.dart';

/// 3 步学习目标向导（PLAN_469）。
///
/// 词数 → 期限（天）→ 每日新词配额，逐步给默认值，可上一步/取消，
/// 最后一步显示摘要后保存。返回 `LearningGoal`（取消返回 null）。
class LearningGoalSetupSheet extends StatefulWidget {
  const LearningGoalSetupSheet({
    super.key,
    required this.i18n,
    this.existing,
    this.wordbooks = const [],
    this.currentWordbookId,
    this.currentBookLanes,
  });

  final AppI18n i18n;
  final LearningGoal? existing;
  final List<Wordbook> wordbooks;
  final int? currentWordbookId;
  final LaneDistribution? currentBookLanes;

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
  late final TextEditingController _reviewController;
  late bool _newWordsEnabled;
  int? _scopeWordbookId;
  bool _showOptions = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final initialQuota = existing?.dailyNewQuota ?? 20;
    _targetController = TextEditingController(
      text: '${existing?.targetWordCount ?? 600}',
    );
    _initialDays = existing == null
        ? 30
        : existing.remainingDays(DateTime.now()).clamp(1, 3650);
    _daysController = TextEditingController(text: '$_initialDays');
    _quotaController = TextEditingController(
      text: '${initialQuota > 0 ? initialQuota : 20}',
    );
    _reviewController = TextEditingController(
      text: '${existing?.dailyReviewLimit ?? 100}',
    );
    _newWordsEnabled = initialQuota > 0;
    _scopeWordbookId = existing?.scopeWordbookId;
  }

  @override
  void dispose() {
    _targetController.dispose();
    _daysController.dispose();
    _quotaController.dispose();
    _reviewController.dispose();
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
        return LearningGoalNumberField(
          key: const ValueKey<String>('goal_step_target'),
          i18n: i18n,
          controller: _targetController,
          min: 10,
          max: 100000,
          unit: i18n.t('practice.learning.word_count_unit'),
        );
      case 1:
        return LearningGoalNumberField(
          key: const ValueKey<String>('goal_step_deadline'),
          i18n: i18n,
          controller: _daysController,
          min: 1,
          max: 3650,
          unit: i18n.t('practice.learning.days_unit'),
        );
      default:
        return _buildQuotaStep(theme);
    }
  }

  Widget _buildQuotaStep(ThemeData theme) {
    final quota = _newWordsEnabled
        ? parseLearningGoalInteger(_quotaController.text, 1, 500)
        : 0;
    final lanes =
        (_scopeWordbookId ?? widget.currentWordbookId) ==
            widget.currentWordbookId
        ? widget.currentBookLanes
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearningGoalNumberField(
          key: const ValueKey('goal_step_quota'),
          i18n: i18n,
          controller: _quotaController,
          min: 1,
          max: 500,
          enabled: _newWordsEnabled,
          unit: i18n.t('practice.learning.word_count_unit'),
          onChanged: () => setState(() {}),
        ),
        if (quota != null) ...[
          const SizedBox(height: 12),
          Text(
            i18n.t(
              'practice.learning.wizard_summary',
              params: {
                'target': _readNumber(_targetController),
                'days': _readNumber(_daysController),
                'quota': quota,
              },
            ),
            style: theme.textTheme.bodySmall,
          ),
        ],
        TextButton.icon(
          key: const ValueKey('goal-plan-options'),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => setState(() => _showOptions = !_showOptions),
          icon: Icon(_showOptions ? Icons.expand_less : Icons.tune_rounded),
          label: Text(i18n.t('practice.learning.plan_options')),
        ),
        if (_showOptions) ...[
          LearningGoalPlanOptions(
            i18n: i18n,
            wordbooks: widget.wordbooks,
            scopeWordbookId: _scopeWordbookId,
            onScopeChanged: (id) => setState(() => _scopeWordbookId = id),
            reviewController: _reviewController,
            newWordsEnabled: _newWordsEnabled,
            onNewWordsChanged: (value) =>
                setState(() => _newWordsEnabled = value),
          ),
          if (quota != null) ...[
            const SizedBox(height: 16),
            LearningGoalAdvicePanel(
              i18n: i18n,
              goal: _makeGoal(reviewLimit: 0),
              lanes: lanes,
              onAdopt: (value) => setState(() {
                _newWordsEnabled = true;
                _quotaController.text = '$value';
              }),
            ),
          ],
        ],
      ],
    );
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
      // Collapsing settings must not unregister an invalid review draft.
      if (parseLearningGoalInteger(_reviewController.text, 0, 100000) == null) {
        setState(() => _showOptions = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _formKey.currentState!.validate();
        });
        return;
      }
      _save();
    } else {
      setState(() => _step += 1);
    }
  }

  int _readNumber(TextEditingController controller) =>
      int.parse(controller.text.trim(), radix: 10);

  void _save() {
    Navigator.of(
      context,
    ).pop(_makeGoal(reviewLimit: _readNumber(_reviewController)));
  }

  LearningGoal _makeGoal({required int reviewLimit}) {
    final now = DateTime.now();
    final existing = widget.existing;
    final days = _readNumber(_daysController);
    // Editing quotas or targets must not silently move an existing deadline.
    final preserveDeadline =
        existing != null &&
        existing.deadline.isAfter(now) &&
        days == _initialDays;
    return LearningGoal(
      targetWordCount: _readNumber(_targetController),
      deadline: preserveDeadline
          ? existing.deadline
          : DateTime(
              now.year,
              now.month,
              now.day + days,
              now.hour,
              now.minute,
              now.second,
              now.millisecond,
              now.microsecond,
            ),
      createdAt: existing?.createdAt ?? now,
      dailyNewQuota: _newWordsEnabled ? _readNumber(_quotaController) : 0,
      dailyReviewLimit: reviewLimit,
      scopeWordbookId: _scopeWordbookId,
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/wordbook.dart';
import '../../state/app_state.dart';
import '../wordbook_localization.dart';
import 'practice_learning_goal_actions.dart';
import 'practice_learning_goal_card.dart';
import 'practice_learning_forecast_card.dart';

Wordbook? _goalWordbook(AppState state) {
  final id = state.learningGoal?.scopeWordbookId;
  return id == null
      ? state.selectedWordbook
      : state.wordbooks.where((book) => book.id == id).firstOrNull;
}

String learningGoalScopeDescription(AppState state, AppI18n i18n) {
  final book = _goalWordbook(state);
  if (book == null) return i18n.t('practice.learning.scope_missing');
  return i18n.t(
    state.learningGoal?.scopeWordbookId == null
        ? 'practice.learning.scope_current'
        : 'practice.learning.scope_fixed',
    params: {'book': localizedWordbookName(i18n, book)},
  );
}

class PracticeLearningGoalSection extends StatefulWidget {
  const PracticeLearningGoalSection({
    super.key,
    required this.state,
    required this.i18n,
    required this.onChooseWordbook,
  });

  final AppState state;
  final AppI18n i18n;
  final VoidCallback onChooseWordbook;

  @override
  State<PracticeLearningGoalSection> createState() =>
      _PracticeLearningGoalSectionState();
}

class _PracticeLearningGoalSectionState
    extends State<PracticeLearningGoalSection>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _refresh());
  }

  void _refresh() {
    if (mounted && _foreground && (ModalRoute.isCurrentOf(context) ?? true)) {
      setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final i18n = widget.i18n;
    final goal = state.learningGoal;
    final book = _goalWordbook(state);
    final report = state.learningGoalProgressReport;
    final card = PracticeLearningGoalCard(
      i18n: i18n,
      goal: goal,
      report: report,
      scopeDescription: learningGoalScopeDescription(state, i18n),
      unavailableMessage: i18n.t(
        book == null
            ? 'practice.learning.scope_missing'
            : book.id != state.selectedWordbook?.id
            ? 'practice.learning.scope_switch_hint'
            : 'practice.learning.scope_load_hint',
      ),
      dailyNewTarget: goal?.dailyNewQuota ?? 10,
      onEditGoal: () => editPracticeLearningGoal(context, state, i18n),
      onClearGoal: () => clearPracticeLearningGoal(context, state, i18n),
      onChooseScope: report == null ? widget.onChooseWordbook : null,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card,
        if (report != null) ...[
          const SizedBox(height: 12),
          PracticeLearningForecastCard(
            i18n: i18n,
            report: report,
            scopeDescription: learningGoalScopeDescription(state, i18n),
          ),
        ],
      ],
    );
  }
}

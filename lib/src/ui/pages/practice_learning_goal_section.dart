import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/wordbook.dart';
import '../../state/app_state.dart';
import '../wordbook_localization.dart';
import 'practice_learning_goal_actions.dart';
import 'practice_learning_goal_card.dart';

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

class PracticeLearningGoalSection extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final goal = state.learningGoal;
    final book = _goalWordbook(state);
    final report = state.learningGoalProgressReport;
    return PracticeLearningGoalCard(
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
      onChooseScope: report == null ? onChooseWordbook : null,
    );
  }
}

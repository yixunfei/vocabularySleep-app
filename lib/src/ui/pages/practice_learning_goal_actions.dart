import 'package:flutter/material.dart';

import '../../core/module_system/module_id.dart';
import '../../i18n/app_i18n.dart';
import '../../models/learning_goal.dart';
import '../../services/app_log_service.dart';
import '../../state/app_state.dart';
import 'learning_goal_setup_sheet.dart';
import 'practice_learning_goal_confirmation.dart';

bool _canManageGoal(BuildContext context, AppState state) =>
    context.mounted &&
    !state.isDisposed &&
    !state.busy &&
    !state.wordbookImportActive &&
    state.isModuleEnabled(ModuleIds.practice);

void _goalMessage(BuildContext context, AppI18n i18n, String key) {
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(i18n.t(key))));
}

void _persistGoal(BuildContext context, AppI18n i18n, VoidCallback mutation) {
  try {
    mutation();
  } catch (error, stack) {
    AppLogService.instance.e(
      'practice',
      'Learning goal settings could not be saved',
      error: error,
      stackTrace: stack,
    );
    _goalMessage(context, i18n, 'practice.learning.goal_save_failed');
  }
}

Future<void> editPracticeLearningGoal(
  BuildContext context,
  AppState state,
  AppI18n i18n,
) async {
  if (!_canManageGoal(context, state)) return;
  final original = state.learningGoal;
  final bookId = state.selectedWordbook?.id;
  final wordsVersion = state.wordsVersion;
  final goal = await showModalBottomSheet<LearningGoal>(
    context: context,
    isScrollControlled: true,
    builder: (_) => LearningGoalSetupSheet(
      i18n: i18n,
      existing: original,
      wordbooks: state.wordbooks,
      currentWordbookId: bookId,
      currentBookLanes:
          state.currentWordbookLearningProgressReport?.laneDistribution,
    ),
  );
  if (!context.mounted) return;
  if (goal == null || !_canManageGoal(context, state)) return;
  if (!identical(original, state.learningGoal) ||
      state.selectedWordbook?.id != bookId ||
      state.wordsVersion != wordsVersion) {
    _goalMessage(context, i18n, 'practice.learning.goal_changed');
    return;
  }
  _persistGoal(context, i18n, () => state.saveLearningGoal(goal));
}

Future<void> clearPracticeLearningGoal(
  BuildContext context,
  AppState state,
  AppI18n i18n,
) async {
  if (!_canManageGoal(context, state)) return;
  final original = state.learningGoal;
  if (original == null) return;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => PracticeLearningGoalConfirmation(i18n: i18n),
  );
  if (!context.mounted) return;
  if (confirmed != true || !_canManageGoal(context, state)) return;
  if (!identical(original, state.learningGoal)) {
    _goalMessage(context, i18n, 'practice.learning.goal_changed');
    return;
  }
  _persistGoal(context, i18n, state.clearLearningGoal);
}

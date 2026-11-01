import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';

/// Scroll the complete confirmation, including actions, above a short keyboard
/// viewport. AlertDialog's fixed actions can overflow with enlarged labels.
class PracticeLearningGoalConfirmation extends StatelessWidget {
  const PracticeLearningGoalConfirmation({super.key, required this.i18n});

  final AppI18n i18n;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                i18n.t('practice.learning.clear_goal_title'),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              Text(i18n.t('practice.learning.clear_goal_message')),
              const SizedBox(height: 24),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(i18n.t('cancel')),
                    ),
                    FilledButton(
                      key: const ValueKey('practice-confirm-clear-goal'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(
                        i18n.t('practice.learning.clear_goal_action'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

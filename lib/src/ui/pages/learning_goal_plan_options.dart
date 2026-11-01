import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/wordbook.dart';
import '../wordbook_localization.dart';
import 'learning_goal_number_field.dart';

class LearningGoalPlanOptions extends StatelessWidget {
  const LearningGoalPlanOptions({
    super.key,
    required this.i18n,
    required this.wordbooks,
    required this.scopeWordbookId,
    required this.onScopeChanged,
    required this.reviewController,
    required this.newWordsEnabled,
    required this.onNewWordsChanged,
  });

  final AppI18n i18n;
  final List<Wordbook> wordbooks;
  final int? scopeWordbookId;
  final ValueChanged<int?> onScopeChanged;
  final TextEditingController reviewController;
  final bool newWordsEnabled;
  final ValueChanged<bool> onNewWordsChanged;

  @override
  Widget build(BuildContext context) {
    final books = {for (final book in wordbooks) book.id: book};
    final labels = <int, String>{
      0: i18n.t('practice.learning.plan_scope_follow'),
      for (final book in books.values)
        book.id: localizedWordbookName(i18n, book),
      if (scopeWordbookId != null && !books.containsKey(scopeWordbookId))
        scopeWordbookId!: i18n.t('practice.learning.scope_missing'),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile.adaptive(
          key: const ValueKey('goal-new-words-enabled'),
          contentPadding: EdgeInsets.zero,
          title: Text(i18n.t('practice.learning.plan_new_enabled')),
          value: newWordsEnabled,
          onChanged: onNewWordsChanged,
        ),
        const SizedBox(height: 12),
        Text(i18n.t('practice.learning.plan_review_limit')),
        const SizedBox(height: 8),
        LearningGoalNumberField(
          key: const ValueKey('goal-review-limit'),
          i18n: i18n,
          controller: reviewController,
          min: 0,
          max: 100000,
          unit: i18n.t('practice.learning.word_count_unit'),
        ),
        const SizedBox(height: 6),
        Text(i18n.t('practice.learning.plan_review_hint')),
        const SizedBox(height: 16),
        DropdownButtonFormField<int>(
          key: ValueKey('goal-scope-${scopeWordbookId ?? 0}'),
          initialValue: scopeWordbookId ?? 0,
          isExpanded: true,
          isDense: false,
          itemHeight: null,
          menuMaxHeight: 320,
          selectedItemBuilder: (_) => [
            for (final label in labels.values)
              Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
          ],
          decoration: InputDecoration(
            labelText: i18n.t('practice.learning.plan_scope'),
            border: const OutlineInputBorder(),
          ),
          items: [
            for (final entry in labels.entries)
              DropdownMenuItem(
                value: entry.key,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    entry.value,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
          onChanged: (id) => onScopeChanged(id == 0 ? null : id),
        ),
      ],
    );
  }
}

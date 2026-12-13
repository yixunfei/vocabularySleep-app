part of 'practice_page.dart';

extension _PracticeHubNavigation on _PracticePageState {
  void _openSection(
    BuildContext context,
    AppState state,
    PracticeHubSection section,
  ) {
    pushModuleRoute<void>(
      context,
      state: state,
      moduleId: ModuleIds.practice,
      builder: (_) => PracticePage(section: section),
    );
  }

  Widget _buildPracticeHome(
    BuildContext context,
    AppState state,
    AppI18n i18n,
  ) {
    final goal = state.learningGoal;
    return ListView(
      key: const ValueKey('practice-home'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        StudyWordbookStatusBar(
          state: state,
          i18n: i18n,
          visibleCount: state.words.length,
          onTap: () => _openPracticeWordbookSheet(context, state, i18n),
          onLoadCurrent: state.loadSelectedWordbook,
        ),
        const SizedBox(height: 12),
        PracticeTodayPlanCard(
          state: state,
          i18n: i18n,
          onStart: (plan) => _openPracticeSession(
            context,
            title: i18n.t('practice.today.title'),
            subtitle: i18n.t(
              'practice.today.scope',
              params: {
                'book': localizedWordbookName(i18n, state.selectedWordbook),
              },
            ),
            words: plan.queue,
            shuffle: false,
            sourceIsCurrent: state.todayPlanLaunchGuard(plan),
          ),
        ),
        const SizedBox(height: 12),
        SettingTile(
          key: const ValueKey('practice-goal-entry'),
          icon: Icons.flag_rounded,
          title: i18n.t(
            goal == null
                ? 'practice.learning.set_goal_action'
                : 'practice.learning.edit_goal_action',
          ),
          subtitle: [
            goal == null
                ? i18n.t('practice.learning.no_goal_message')
                : i18n.t(
                    'practice.hub.goal_quota',
                    params: {'quota': goal.dailyNewQuota},
                  ),
            learningGoalScopeDescription(state, i18n),
          ].join('\n'),
          onTap: () => editPracticeLearningGoal(context, state, i18n),
        ),
        if (goal != null)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              key: const ValueKey('practice-clear-goal'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => clearPracticeLearningGoal(context, state, i18n),
              icon: const Icon(Icons.flag_outlined),
              label: Text(i18n.t('practice.learning.clear_goal_action')),
            ),
          ),
        const SizedBox(height: 12),
        SettingTile(
          key: const ValueKey('practice-free-entry'),
          icon: Icons.tune_rounded,
          title: i18n.t('practice.hub.free_title'),
          subtitle: i18n.t('inline.ui.pages.practice_page.quick_start_c5b829'),
          onTap: () =>
              _openSection(context, state, PracticeHubSection.freePractice),
        ),
        const SizedBox(height: 12),
        SettingTile(
          key: const ValueKey('practice-progress-entry'),
          icon: Icons.insights_rounded,
          title: i18n.t('practice.hub.progress_title'),
          subtitle: i18n.t('practice.learning.card_title'),
          onTap: () =>
              _openSection(context, state, PracticeHubSection.progress),
        ),
      ],
    );
  }
}

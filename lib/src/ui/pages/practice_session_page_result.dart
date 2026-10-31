part of 'practice_session_page.dart';

extension _PracticeSessionResult on _PracticeSessionPageState {
  void _openResultPractice(List<WordEntry> words, String title) {
    final state = ref.read(appStateProvider);
    if (words.isEmpty ||
        state.busy ||
        state.wordbookImportActive ||
        !ensureModuleRouteAccess(
          context,
          state: state,
          moduleId: ModuleIds.practice,
        )) {
      return;
    }
    // A fresh route owns its own definition. In particular, a subset must not
    // inherit the source round's rotation cursor or shuffle metadata.
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => PracticeSessionPage(title: title, words: words),
      ),
    );
  }

  Widget _resultWords(AppI18n i18n, List<WordEntry> words, String label) =>
      ExpansionTile(
        title: Text(label),
        childrenPadding: const EdgeInsets.only(bottom: 12),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final word in words.take(8))
                ActionChip(
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  label: Text(word.word),
                  onPressed: () => pushModuleRoute<void>(
                    context,
                    state: ref.read(appStateProvider),
                    moduleId: ModuleIds.practice,
                    builder: (_) => WordDetailPage(
                      initialWord: word,
                      lockToInitialEntry: true,
                    ),
                  ),
                ),
            ],
          ),
        ],
      );

  List<Widget> _buildResult(BuildContext context, AppI18n i18n) {
    final snapshot = _sessionEngine.snapshot;
    final outcome = PracticeRoundOutcome(snapshot);
    final rememberedWords = outcome.remembered;
    final reinforce = outcome.reinforce;
    final accuracy = snapshot.answeredCount == 0
        ? 0
        : (snapshot.rememberedCount / snapshot.answeredCount * 100).round();
    final state = ref.read(appStateProvider);
    return [
      Card(
        key: const ValueKey('practice-session-result'),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: i18n.t(
                  'inline.ui.pages.practice_session_page.session_completed_363753',
                ),
                subtitle: i18n.t(
                  'inline.ui.pages.practice_session_page.you_have_completed_this_practice_session_1c65da',
                ),
              ),
              const SizedBox(height: 12),
              Text(
                i18n.t(
                  'practice.feedback.recall_rate',
                  params: {'accuracy': accuracy},
                ),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(
                i18n.t(
                  'practice.result.counts',
                  params: {
                    'attempts': outcome.attempts,
                    'unique': outcome.uniqueCount,
                    'reinforce': reinforce.length,
                  },
                ),
                key: const ValueKey('practice-result-counts'),
              ),
              if (reinforce.isNotEmpty)
                FilledButton.icon(
                  key: const ValueKey('practice-result-reinforce'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () => _openResultPractice(
                    reinforce,
                    i18n.t('practice.result.reinforce_title'),
                  ),
                  icon: const Icon(Icons.fitness_center_rounded),
                  label: Text(
                    i18n.t(
                      'inline.ui.pages.practice_session_page.retry_weak_words_c930e2',
                    ),
                  ),
                ),

              Text(i18n.t('practice.result.latest_rule')),
              AiStudyEntry(
                i18n: i18n,
                summary: i18n.t(
                  'ai.session_counts',
                  params: {
                    'attempts': outcome.attempts,
                    'remembered': snapshot.rememberedCount,
                    'reinforce': reinforce.length,
                  },
                ),
              ),
              PracticeQualitySummary(
                i18n: i18n,
                counts: {
                  for (final quality in AnswerQuality.values)
                    quality.storageValue: snapshot.answers
                        .where((a) => a.quality == quality)
                        .length,
                },
                objectiveAnswered: snapshot.answers
                    .where((a) => a.objectiveCorrect != null)
                    .length,
                objectiveCorrect: snapshot.answers
                    .where((a) => a.objectiveCorrect == true)
                    .length,
              ),
              if (reinforce.isNotEmpty)
                _resultWords(
                  i18n,
                  reinforce,
                  i18n.t('practice.result.reinforce_title'),
                ),
              if (rememberedWords.isNotEmpty)
                _resultWords(
                  i18n,
                  rememberedWords,
                  i18n.t(
                    'inline.ui.pages.practice_session_page.remembered_words_7a959b',
                  ),
                ),
              if (outcome.reasonCounts.isNotEmpty)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in outcome.reasonCounts.entries)
                      Chip(
                        label: Text(
                          '${practiceWeakReasonLabel(i18n, entry.key)} × ${entry.value}',
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            key: const ValueKey('practice-result-repeat'),
            onPressed: () => _handlePrimaryAction(state),
            icon: Icon(_primaryActionIcon),
            label: Text(_primaryActionLabel(i18n)),
          ),
          if (rememberedWords.isNotEmpty)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => _openResultPractice(
                rememberedWords,
                i18n.t(
                  'inline.ui.pages.practice_page_sections.review_remembered_a87a77',
                ),
              ),
              icon: const Icon(Icons.auto_awesome_rounded),
              label: Text(
                i18n.t(
                  'inline.ui.pages.practice_page_sections.review_remembered_a87a77',
                ),
              ),
            ),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded),
            label: Text(
              i18n.t('inline.ui.pages.practice_session_page.finish_10bd36'),
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      ValueListenableBuilder<int>(
        valueListenable: state.practiceRevisionListenable,
        builder: (context, revision, child) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (state.selectedWordbook != null) ...[
              Text(
                i18n.t(
                  'practice.today.scope',
                  params: {
                    'book': localizedWordbookName(i18n, state.selectedWordbook),
                  },
                ),
              ),
              PracticeTodayPlanCard(
                state: state,
                i18n: i18n,
                onStart: (plan) => _openResultPractice(
                  plan.queue,
                  i18n.t('practice.today.title'),
                ),
              ),
            ],
            OutlinedButton.icon(
              key: const ValueKey('practice-result-report'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => pushModuleRoute<void>(
                context,
                state: state,
                moduleId: ModuleIds.practice,
                builder: (_) => const PracticeReviewPage(),
              ),
              icon: const Icon(Icons.insights_rounded),
              label: Text(
                i18n.t(
                  'inline.ui.pages.practice_review_page.practice_review_ba0771',
                ),
              ),
            ),
            OutlinedButton.icon(
              key: const ValueKey('practice-result-notebook'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => pushModuleRoute<void>(
                context,
                state: state,
                moduleId: ModuleIds.practice,
                builder: (_) => const PracticeNotebookPage(),
              ),
              icon: const Icon(Icons.bookmarks_outlined),
              label: Text(i18n.t('practice.result.open_notebook')),
            ),
          ],
        ),
      ),
    ];
  }
}

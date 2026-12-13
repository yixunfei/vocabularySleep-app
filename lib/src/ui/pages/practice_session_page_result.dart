part of 'practice_session_page.dart';

const _practiceResultWordPreviewSize = 8;

extension _PracticeSessionResult on _PracticeSessionPageState {
  void _openReadingFromRound(
    AppState state,
    AppI18n i18n,
    PracticeRoundOutcome? outcome,
  ) {
    final ReadingWordSource all, reinforce;
    final allLabel = i18n.t('reading.source.answered');
    final reinforceLabel = i18n.t('practice.result.reinforce_title');
    if (outcome != null) {
      all = ReadingWordSource.entries(allLabel, outcome.all);
      reinforce = ReadingWordSource.entries(reinforceLabel, outcome.reinforce);
    } else {
      final checkpoint = _pinnedCheckpoint;
      final summary = _pinnedOutcome!;
      ReadingWordSource source(
        PinnedPracticeSubset subset,
        String label,
        int count,
      ) => ReadingWordSource(
        label: label,
        count: count,
        load: (offset, limit) async => [
          for (final (position, entry) in await state.readPinnedReadingEntries(
            checkpoint,
            subset,
            offset: offset,
            limit: limit,
          ))
            (
              entry: entry,
              pinned: (
                session: checkpoint.sessionId,
                snapshot: checkpoint.contentSnapshot.id,
                position: position,
              ),
            ),
        ],
      );
      all = source(PinnedPracticeSubset.all, allLabel, summary.uniqueCount);
      reinforce = source(
        PinnedPracticeSubset.reinforce,
        reinforceLabel,
        summary.reinforceCount,
      );
    }
    openReadingCreation(
      context,
      state: state,
      sources: [all, if (reinforce.count > 0) reinforce],
    );
  }

  void _openResultSubset(
    PinnedPracticeSubset subset,
    List<WordEntry> preview,
    String title,
  ) {
    if (_isPinned) {
      _startPinnedFork(subset, title);
    } else {
      _openResultPractice(preview, title);
    }
  }

  void _openResultPractice(
    List<WordEntry> words,
    String title, {
    bool Function()? sourceIsCurrent,
  }) {
    final state = ref.read(appStateProvider);
    if (words.isEmpty ||
        sourceIsCurrent?.call() == false ||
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
        builder: (_) => PracticeSessionLaunchPage(
          title: title,
          words: words,
          sourceIsCurrent: sourceIsCurrent,
        ),
      ),
    );
  }

  Widget _resultWords(
    AppI18n i18n,
    List<WordEntry> words,
    String label, {
    required PinnedPracticeSubset subset,
    required int count,
  }) => ExpansionTile(
    title: Text(label),
    childrenPadding: const EdgeInsets.only(bottom: 12),
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final word in words.take(_practiceResultWordPreviewSize))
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
                  useFrozenEntry: _isPinned,
                ),
              ),
            ),
        ],
      ),
      if (count > _practiceResultWordPreviewSize || count > words.length)
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => _openResultWords(words, label, subset, count),
          child: Text(
            i18n.t('practice.result.browse_words', params: {'count': count}),
          ),
        ),
    ],
  );

  void _openResultWords(
    List<WordEntry> words,
    String label,
    PinnedPracticeSubset subset,
    int count,
  ) {
    final state = ref.read(appStateProvider);
    final checkpoint = _isPinned ? _pinnedCheckpoint : null;
    pushModuleRoute<void>(
      context,
      state: state,
      moduleId: ModuleIds.practice,
      builder: (_) => PracticeResultWordsPage(
        title: label,
        count: count,
        useFrozenEntries: checkpoint != null,
        load: (offset, limit) async => checkpoint == null
            ? words.sublist(offset, offset + limit)
            : state.readPinnedPracticeOutcomeEntries(
                checkpoint,
                subset,
                offset: offset,
                limit: limit,
              ),
      ),
    );
  }

  List<Widget> _buildResult(BuildContext context, AppI18n i18n) {
    final snapshot = _isPinned ? null : _sessionEngine.snapshot;
    final outcome = snapshot == null ? null : PracticeRoundOutcome(snapshot);
    final pinned = _pinnedOutcome;
    final rememberedWords = _isPinned ? _pinnedRemembered : outcome!.remembered;
    final reinforce = _isPinned ? _pinnedReinforce : outcome!.reinforce;
    final attempts = _isPinned ? pinned!.attempts : outcome!.attempts;
    final uniqueCount = _isPinned ? pinned!.uniqueCount : outcome!.uniqueCount;
    final reinforceCount = _isPinned
        ? pinned!.reinforceCount
        : reinforce.length;
    final rememberedCount = _isPinned
        ? pinned!.rememberedCount
        : rememberedWords.length;
    final rememberedAttempts = _isPinned
        ? _pinnedCheckpoint.remembered
        : snapshot!.rememberedCount;
    final reasons = _isPinned ? pinned!.reasonCounts : outcome!.reasonCounts;
    final qualityCounts = _isPinned
        ? pinned!.qualityCounts
        : {
            for (final quality in AnswerQuality.values)
              quality.storageValue: snapshot!.answers
                  .where((a) => a.quality == quality)
                  .length,
          };
    final objectiveAnswered = _isPinned
        ? pinned!.objectiveAnswered
        : snapshot!.answers.where((a) => a.objectiveCorrect != null).length;
    final objectiveCorrect = _isPinned
        ? pinned!.objectiveCorrect
        : snapshot!.answers.where((a) => a.objectiveCorrect == true).length;
    final accuracy = attempts == 0
        ? 0
        : (rememberedAttempts / attempts * 100).round();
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
                    'attempts': attempts,
                    'unique': uniqueCount,
                    'reinforce': reinforceCount,
                  },
                ),
                key: const ValueKey('practice-result-counts'),
              ),
              Text(
                i18n.t(
                  'reading.source.remembered_attempts',
                  params: {'count': rememberedAttempts},
                ),
              ),
              if (objectiveAnswered == 0)
                Text(i18n.t('reading.source.no_objective')),
              if (reinforceCount > 0)
                FilledButton.icon(
                  key: const ValueKey('practice-result-reinforce'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () => _openResultSubset(
                    PinnedPracticeSubset.reinforce,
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
              if (attempts > 0 && state.isModuleEnabled(ModuleIds.studyReading))
                OutlinedButton.icon(
                  onPressed: state.busy || state.wordbookImportActive
                      ? null
                      : () => _openReadingFromRound(state, i18n, outcome),
                  icon: const Icon(Icons.auto_stories_outlined),
                  label: Text(i18n.t('reading.source.from_round')),
                ),
              AiStudyEntry(
                i18n: i18n,
                summary: i18n.t(
                  'ai.session_counts',
                  params: {
                    'attempts': attempts,
                    'remembered': rememberedAttempts,
                    'reinforce': reinforceCount,
                  },
                ),
              ),
              PracticeQualitySummary(
                i18n: i18n,
                counts: qualityCounts,
                objectiveAnswered: objectiveAnswered,
                objectiveCorrect: objectiveCorrect,
              ),
              if (reinforceCount > 0)
                _resultWords(
                  i18n,
                  reinforce,
                  i18n.t('practice.result.reinforce_title'),
                  subset: PinnedPracticeSubset.reinforce,
                  count: reinforceCount,
                ),
              if (rememberedCount > 0)
                _resultWords(
                  i18n,
                  rememberedWords,
                  i18n.t(
                    'inline.ui.pages.practice_session_page.remembered_words_7a959b',
                  ),
                  subset: PinnedPracticeSubset.remembered,
                  count: rememberedCount,
                ),
              if (reasons.isNotEmpty)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in reasons.entries)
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
          if (rememberedCount > 0)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => _openResultSubset(
                PinnedPracticeSubset.remembered,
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
                  sourceIsCurrent: state.todayPlanLaunchGuard(plan),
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

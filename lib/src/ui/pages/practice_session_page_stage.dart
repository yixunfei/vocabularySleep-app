part of 'practice_session_page.dart';

extension _PracticeSessionStage on _PracticeSessionPageState {
  List<Widget> _buildSession(
    BuildContext context,
    AppState state,
    AppI18n i18n,
    WordEntry current,
    int total,
    double progress, {
    required bool dockFlashcardActions,
  }) {
    final questionType = _resolvedQuestionType;
    final compactObjective =
        (questionType == PracticeQuestionType.meaningChoice ||
            questionType == PracticeQuestionType.spelling) &&
        MediaQuery.sizeOf(context).width <= 600;
    return <Widget>[
      _buildProgressCard(
        context,
        state,
        i18n,
        total,
        progress,
        compact: compactObjective,
      ),
      if (_contentNotice(current) case final notice?)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            i18n.t(notice),
            key: const ValueKey('practice-content-notice'),
          ),
        ),
      SizedBox(height: compactObjective ? 8 : 16),
      ...switch (questionType) {
        PracticeQuestionType.flashcard => _buildFlashcardQuestion(
          context,
          state,
          i18n,
          current,
          showAnswerActions: !dockFlashcardActions,
        ),
        PracticeQuestionType.meaningChoice ||
        PracticeQuestionType.spelling => _buildObjectiveQuestion(
          context,
          state,
          i18n,
          current,
          compact: compactObjective,
        ),
        PracticeQuestionType.mixed => const <Widget>[],
      },
      const SizedBox(height: 12),
      OutlinedButton.icon(
        key: const ValueKey('practice-word-details'),
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
        onPressed: () => pushModuleRoute<void>(
          context,
          state: state,
          moduleId: ModuleIds.practice,
          builder: (_) => WordDetailPage(
            initialWord: current,
            lockToInitialEntry: true,
            useFrozenEntry: _isPinned,
            allowStudyAssistant:
                _resolvedQuestionType == PracticeQuestionType.flashcard
                ? _revealed
                : _objectiveAnswered,
          ),
        ),
        icon: const Icon(Icons.menu_book_outlined),
        label: Text(i18n.t('practice.content.details')),
      ),
      Text(
        i18n.t('practice.content.audio_hint'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ];
  }

  Widget _buildProgressCard(
    BuildContext context,
    AppState state,
    AppI18n i18n,
    int total,
    double progress, {
    required bool compact,
  }) {
    final title = i18n.t(
      'inline.ui.pages.practice_session_page.session_progress_3fa31c',
    );
    final position = i18n.t(
      'inline.ui.pages.practice_session_page.item_index_1_of_total_d48de9',
      params: <String, Object?>{'index': _index + 1, 'total': total},
    );
    final indicator = Semantics(
      label: title,
      value: position,
      child: ExcludeSemantics(child: LinearProgressIndicator(value: progress)),
    );
    final settings = _buildSessionSettingsButton(i18n);
    if (compact && !_sessionSettingsExpanded) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.subtitle ?? position,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    indicator,
                  ],
                ),
              ),
              const SizedBox(width: 8),
              settings,
            ],
          ),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SectionHeader(title: title, subtitle: widget.subtitle ?? position),
            const SizedBox(height: 12),
            indicator,
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      Chip(
                        avatar: Icon(
                          practiceQuestionTypeIcon(_questionType),
                          size: 16,
                        ),
                        label: Text(
                          practiceQuestionTypeLabel(i18n, _questionType),
                        ),
                      ),
                      if (_autoAddWeakWordsToTask)
                        Chip(
                          avatar: const Icon(
                            Icons.playlist_add_check_rounded,
                            size: 16,
                          ),
                          label: Text(
                            i18n.t(
                              'inline.ui.pages.practice_session_page.auto_task_sync_e022a9',
                            ),
                          ),
                        ),
                      if (_autoPlayPronunciation)
                        Chip(
                          avatar: const Icon(Icons.volume_up_rounded, size: 16),
                          label: Text(
                            i18n.t(
                              'inline.ui.pages.practice_session_page.auto_pronunciation_88fe0a',
                            ),
                          ),
                        ),
                      if (_hintRevealed)
                        Chip(
                          avatar: const Icon(
                            Icons.lightbulb_outline_rounded,
                            size: 16,
                          ),
                          label: Text(
                            i18n.t(
                              'inline.ui.pages.practice_session_page.hints_open_cd49e0',
                            ),
                          ),
                        ),
                      Chip(
                        avatar: Icon(
                          _answerFeedbackDialogEnabled
                              ? Icons.celebration_rounded
                              : Icons.notifications_off_outlined,
                          size: 16,
                        ),
                        label: Text(
                          _answerFeedbackDialogEnabled
                              ? i18n.t(
                                  'inline.ui.pages.practice_session_page.answer_popup_on_a723da',
                                )
                              : i18n.t(
                                  'inline.ui.pages.practice_session_page.answer_popup_off_3cbd34',
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                settings,
              ],
            ),
            if (_sessionSettingsExpanded) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                i18n.t(
                  'inline.ui.pages.practice_session_page.session_settings_35f8c2',
                ),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                i18n.t(
                  'inline.ui.pages.practice_session_page.question_mode_automation_toggles_and_answer_popup_behavi_4a6189',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _sessionAvailableQuestionTypes
                    .map(
                      (type) => ChoiceChip(
                        selected: _questionType == type,
                        avatar: Icon(practiceQuestionTypeIcon(type), size: 16),
                        label: Text(practiceQuestionTypeLabel(i18n, type)),
                        onSelected: (selected) {
                          if (!selected) {
                            return;
                          }
                          _updateSession(() {
                            _questionType = type;
                          });
                          state.updatePracticeSessionPreferences(
                            defaultQuestionType: type,
                          );
                          _queueRecoveryViewSave(state);
                          _prepareCurrentQuestion();
                        },
                      ),
                    )
                    .toList(growable: false),
              ),
              const SizedBox(height: 12),
              SwitchListTile.adaptive(
                key: const ValueKey<String>('practice-auto-task-switch'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  i18n.t(
                    'inline.ui.pages.practice_session_page.auto_add_missed_words_to_task_list_c14c46',
                  ),
                ),
                subtitle: Text(
                  i18n.t(
                    'inline.ui.pages.practice_session_page.when_enabled_tapping_not_yet_also_adds_the_current_word_19b1a7',
                  ),
                ),
                value: _autoAddWeakWordsToTask,
                onChanged: (value) {
                  _updateSession(() {
                    _autoAddWeakWordsToTask = value;
                  });
                  state.updatePracticeSessionPreferences(
                    autoAddWeakWordsToTask: value,
                  );
                  _queueRecoveryViewSave(state);
                },
              ),
              SwitchListTile.adaptive(
                key: const ValueKey<String>('practice-auto-play-switch'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  i18n.t(
                    'inline.ui.pages.practice_session_page.auto_play_pronunciation_753fca',
                  ),
                ),
                subtitle: Text(
                  i18n.t(
                    'inline.ui.pages.practice_session_page.automatically_play_the_current_word_pronunciation_when_a_deffde',
                  ),
                ),
                value: _autoPlayPronunciation,
                onChanged: (value) {
                  _updateSession(() {
                    _autoPlayPronunciation = value;
                    _lastAutoPlayedKey = null;
                  });
                  state.updatePracticeSessionPreferences(
                    autoPlayPronunciation: value,
                  );
                  _queueRecoveryViewSave(state);
                  if (value) {
                    _maybeAutoPlayCurrentWord(state, force: true);
                  }
                },
              ),
              SwitchListTile.adaptive(
                key: const ValueKey<String>('practice-hint-default-switch'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  i18n.t(
                    'inline.ui.pages.practice_session_page.show_hints_by_default_244613',
                  ),
                ),
                subtitle: Text(
                  i18n.t(
                    'inline.ui.pages.practice_session_page.keep_field_hints_expanded_when_a_new_card_opens_useful_f_449fbd',
                  ),
                ),
                value: _hintRevealed,
                onChanged: (value) {
                  _updateSession(() {
                    _hintRevealed = value;
                    _showHintsByDefault = value;
                  });
                  state.updatePracticeSessionPreferences(
                    showHintsByDefault: value,
                  );
                  _queueRecoveryViewSave(state);
                },
              ),
              SwitchListTile.adaptive(
                key: const ValueKey<String>('practice-answer-feedback-switch'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  i18n.t(
                    'inline.ui.pages.practice_session_page.show_answer_popup_ea92f3',
                  ),
                ),
                subtitle: Text(i18n.t('practice.feedback.quick_defaults')),
                value: _answerFeedbackDialogEnabled,
                onChanged: (value) {
                  _updateSession(() {
                    _answerFeedbackDialogEnabled = value;
                  });
                  state.updatePracticeSessionPreferences(
                    showAnswerFeedbackDialog: value,
                  );
                  _queueRecoveryViewSave(state);
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSessionSettingsButton(AppI18n i18n) => IconButton.filledTonal(
    key: const ValueKey<String>('practice-session-settings-toggle'),
    tooltip: i18n.t(
      'inline.ui.pages.practice_session_page.session_settings_35f8c2',
    ),
    onPressed: () => _updateSession(() {
      _sessionSettingsExpanded = !_sessionSettingsExpanded;
    }),
    icon: Icon(
      _sessionSettingsExpanded ? Icons.expand_less_rounded : Icons.tune_rounded,
    ),
  );

  List<Widget> _buildFlashcardQuestion(
    BuildContext context,
    AppState state,
    AppI18n i18n,
    WordEntry current, {
    required bool showAnswerActions,
  }) {
    final pendingFeedback = _pendingFeedbackForCurrent(current);
    final meaning = _practiceMeaningForEntry(current);
    return <Widget>[
      WordCard(
        word: current,
        i18n: i18n,
        density: WordCardDensity.practice,
        revealPracticeAnswer: _revealed,
        showFields: _hintRevealed,
        isFavorite: state.isFavoriteEntry(current),
        isTaskWord: state.isTaskEntry(current),
        onPlayPronunciation: () => state.previewPronunciation(current.word),
        footer: Wrap(
          spacing: 12,
          runSpacing: 12,
          children: <Widget>[
            OutlinedButton.icon(
              onPressed: () {
                _updateSession(() {
                  _hintRevealed = !_hintRevealed;
                });
              },
              icon: const Icon(Icons.lightbulb_outline_rounded),
              label: Text(
                _hintRevealed
                    ? i18n.t(
                        'inline.ui.pages.practice_session_page.hide_hint_cb9853',
                      )
                    : i18n.t(
                        'inline.ui.pages.practice_session_page.show_hint_ce8f2a',
                      ),
              ),
            ),
            FilledButton.tonalIcon(
              onPressed: () {
                _updateSession(() {
                  _revealed = !_revealed;
                });
              },
              icon: const Icon(Icons.visibility_rounded),
              label: Text(
                _revealed
                    ? i18n.t(
                        'inline.ui.pages.practice_session_page.hide_answer_484a2b',
                      )
                    : i18n.t(
                        'inline.ui.pages.practice_session_page.reveal_answer_1acf1b',
                      ),
              ),
            ),
            if (_revealed && pendingFeedback == null && meaning.isNotEmpty)
              PracticeRecallCheckButton(
                i18n: i18n,
                word: current.word,
                meaning: meaning,
              ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      if (showAnswerActions) ...[
        _buildFlashcardActions(
          state,
          i18n,
          enabled: pendingFeedback == null && _saveAttempt == null,
        ),
        const SizedBox(height: 16),
      ],
      _buildWeakReasonSelector(context, i18n),
      if (pendingFeedback != null) ...<Widget>[
        const SizedBox(height: 16),
        _buildInlineAnswerFeedbackCard(
          context,
          state: state,
          i18n: i18n,
          feedback: pendingFeedback,
        ),
      ],
    ];
  }

  Widget _buildCompactFlashcardActions(
    BuildContext context,
    AppState state,
    AppI18n i18n,
  ) => Material(
    elevation: 2,
    color: Theme.of(context).colorScheme.surface,
    child: SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: _buildFlashcardActions(
        state,
        i18n,
        enabled: _saveAttempt == null,
        compact: true,
      ),
    ),
  );

  Widget _buildFlashcardActions(
    AppState state,
    AppI18n i18n, {
    required bool enabled,
    bool compact = false,
  }) {
    final questionRevision = _questionRevision;
    final minimum = compact ? const Size(0, 48) : null;
    return Row(
      children: <Widget>[
        Expanded(
          child: OutlinedButton.icon(
            style: minimum == null
                ? null
                : OutlinedButton.styleFrom(minimumSize: minimum),
            onPressed: enabled
                ? () => _markResult(
                    state,
                    false,
                    questionRevision: questionRevision,
                  )
                : null,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(
              i18n.t('inline.ui.pages.practice_session_page.not_yet_b8d1a5'),
              textAlign: TextAlign.center,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton.icon(
            style: minimum == null
                ? null
                : FilledButton.styleFrom(minimumSize: minimum),
            onPressed: enabled
                ? () => _markResult(
                    state,
                    true,
                    questionRevision: questionRevision,
                  )
                : null,
            icon: const Icon(Icons.check_rounded),
            label: Text(
              i18n.t('inline.ui.pages.practice_session_page.remembered_09b693'),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildObjectiveQuestion(
    BuildContext context,
    AppState state,
    AppI18n i18n,
    WordEntry current, {
    required bool compact,
  }) {
    final pendingFeedback = _pendingFeedbackForCurrent(current);
    final questionRevision = _questionRevision;
    final spelling = _resolvedQuestionType == PracticeQuestionType.spelling;
    final instructions = spelling
        ? i18n.t(
            'inline.ui.pages.practice_session_page.type_the_correct_spelling_from_the_meaning_8184d0',
          )
        : i18n.t(
            'inline.ui.pages.practice_session_page.choose_the_correct_meaning_for_the_word_ae2c33',
          );
    return <Widget>[
      Card(
        child: Padding(
          padding: EdgeInsets.all(compact ? 12 : 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                practiceQuestionTypeLabel(i18n, _resolvedQuestionType),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              SizedBox(height: compact ? 4 : 8),
              if (!spelling || !compact) ...[
                Text(instructions),
                SizedBox(height: compact ? 4 : 14),
              ],
              if (!spelling)
                _buildMeaningChoiceBody(
                  context,
                  state,
                  i18n,
                  current,
                  compact: compact,
                )
              else
                _buildSpellingBody(
                  context,
                  state,
                  i18n,
                  current,
                  compact: compact,
                  inputHint: compact ? instructions : null,
                ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
      if (pendingFeedback != null)
        _buildInlineAnswerFeedbackCard(
          context,
          state: state,
          i18n: i18n,
          feedback: pendingFeedback,
        )
      else if (_objectiveAnswered)
        FilledButton.icon(
          onPressed: () => _continueObjectiveQuestion(state, questionRevision),
          icon: Icon(
            _objectiveCorrect
                ? Icons.check_circle_rounded
                : Icons.navigate_next_rounded,
          ),
          label: Text(
            _objectiveCorrect
                ? i18n.t('toolbox.breathing.continue_select')
                : i18n.t(
                    'inline.ui.pages.practice_session_page.continue_as_weak_89da0c',
                  ),
          ),
        )
      else if (spelling)
        FilledButton.icon(
          onPressed: _submitSpelling,
          icon: const Icon(Icons.task_alt_rounded),
          label: Text(
            i18n.t('inline.ui.pages.practice_session_page.submit_4bdd5b'),
          ),
        ),
    ];
  }

  _PendingPracticeAnswerFeedback? _pendingFeedbackForCurrent(
    WordEntry current,
  ) {
    final pending = _pendingAnswerFeedback;
    if (pending == null ||
        pending.question != _currentQuestion ||
        !_isSameWord(pending.current, current)) {
      return null;
    }
    return pending;
  }

  bool _isCurrentFeedback(_PendingPracticeAnswerFeedback feedback) =>
      mounted &&
      _saveAttempt == null &&
      feedback.question == _currentQuestion &&
      identical(
        feedback.confirmationToken,
        _pendingAnswerFeedback?.confirmationToken,
      );

  Widget _buildMeaningChoiceBody(
    BuildContext context,
    AppState state,
    AppI18n i18n,
    WordEntry current, {
    required bool compact,
  }) {
    final correctMeaning = _practiceMeaningForEntry(current);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                current.word,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            IconButton.filledTonal(
              onPressed: () => state.previewPronunciation(current.word),
              icon: const Icon(Icons.volume_up_rounded),
              tooltip: i18n.t('playPronunciation'),
            ),
          ],
        ),
        SizedBox(height: compact ? 6 : 14),
        ..._meaningOptions.map((option) {
          final trimmedOption = option.trim();
          final trimmedCorrectMeaning = correctMeaning.trim();
          final selected =
              _objectiveSubmittedAnswer?.trim().isNotEmpty == true &&
              _objectiveSubmittedAnswer!.trim() == trimmedOption;
          final isCorrectOption = trimmedOption == trimmedCorrectMeaning;
          final color = !_objectiveAnswered
              ? null
              : isCorrectOption
              ? Theme.of(context).colorScheme.primaryContainer
              : selected
              ? Theme.of(context).colorScheme.errorContainer
              : null;
          return Padding(
            padding: EdgeInsets.only(bottom: compact ? 6 : 10),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.tonal(
                style: FilledButton.styleFrom(
                  backgroundColor: color,
                  minimumSize: compact ? const Size(0, 48) : null,
                  padding: EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: compact ? 8 : 16,
                  ),
                ),
                onPressed: _objectiveAnswered
                    ? null
                    : () => _submitMeaningChoice(option),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(option),
                ),
              ),
            ),
          );
        }),
        if (_objectiveAnswered)
          Text(
            _objectiveCorrect
                ? i18n.t('inline.ui.pages.practice_session_page.correct_c3dccf')
                : i18n.t(
                    'inline.ui.pages.practice_session_page.not_quite_correct_answer_correctmeaning_766850',
                    params: <String, Object?>{'correctMeaning': correctMeaning},
                  ),
          ),
      ],
    );
  }

  Widget _buildSpellingBody(
    BuildContext context,
    AppState state,
    AppI18n i18n,
    WordEntry current, {
    required bool compact,
    required String? inputHint,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                _practiceMeaningForEntry(current).isEmpty
                    ? current.word
                    : _practiceMeaningForEntry(current),
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton.filledTonal(
              onPressed: () => state.previewPronunciation(current.word),
              icon: const Icon(Icons.volume_up_rounded),
              tooltip: i18n.t('playPronunciation'),
            ),
          ],
        ),
        SizedBox(height: compact ? 8 : 14),
        Semantics(
          hint: inputHint,
          child: TextField(
            key: const ValueKey<String>('practice-spelling-input'),
            controller: _spellingController,
            focusNode: _spellingFocusNode,
            enabled: !_objectiveAnswered,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submitSpelling(),
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              labelText: i18n.t(
                'inline.ui.pages.practice_session_page.type_the_word_48e7a0',
              ),
            ),
          ),
        ),
        if (_objectiveAnswered) ...<Widget>[
          const SizedBox(height: 12),
          Text(
            _objectiveCorrect
                ? i18n.t(
                    'inline.ui.pages.practice_session_page.correct_spelling_80e1f8',
                  )
                : i18n.t(
                    'inline.ui.pages.practice_session_page.not_quite_correct_spelling_current_word_96d345',
                    params: <String, Object?>{'word': current.word},
                  ),
          ),
        ],
      ],
    );
  }

  Widget _buildWeakReasonSelector(BuildContext context, AppI18n i18n) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              i18n.t(
                'inline.ui.pages.practice_session_page.if_missed_what_was_the_main_blocker_9b55cd',
              ),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              i18n.t(
                'inline.ui.pages.practice_session_page.multiple_choices_are_allowed_reasons_sync_to_the_wrong_n_b1e871',
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: practiceWeakReasonIds
                  .map(
                    (reasonId) => FilterChip(
                      selected: _selectedWeakReasons.contains(reasonId),
                      avatar: Icon(practiceWeakReasonIcon(reasonId), size: 16),
                      label: Text(practiceWeakReasonLabel(i18n, reasonId)),
                      onSelected: (selected) {
                        _updateSession(() {
                          if (selected) {
                            _selectedWeakReasons.add(reasonId);
                          } else {
                            _selectedWeakReasons.remove(reasonId);
                          }
                        });
                      },
                    ),
                  )
                  .toList(growable: false),
            ),
          ],
        ),
      ),
    );
  }
}

part of 'practice_session_page.dart';

extension _PracticeFeedback on _PracticeSessionPageState {
  (String, bool) _reasonSuggestion(AppState state, WordEntry word) {
    try {
      final advice = const LocalWeakReasonAdvisor().adviseForWord(
        weakReasonCounts: state.practiceWeakReasonHistoryCounts(word),
      );
      for (final item in advice) {
        if (item.kind == WeakReasonAdviceKind.focusReason) {
          return (item.reasonId, true);
        }
      }
    } catch (_) {
      // Missing/unreadable evidence never becomes an invented historical count.
    }
    return (
      switch (_resolvedQuestionType) {
        PracticeQuestionType.meaningChoice => 'meaning',
        PracticeQuestionType.spelling => 'spelling',
        _ => 'recall',
      },
      false,
    );
  }

  Widget _buildInlineAnswerFeedbackCard(
    BuildContext context, {
    required AppState state,
    required AppI18n i18n,
    required _PendingPracticeAnswerFeedback feedback,
  }) {
    final theme = Theme.of(context);
    final meaning = _practiceMeaningForEntry(feedback.current);
    final isLastItem = _index + 1 >= _sessionLength;
    final selectedReasons = feedback.weakReasonIds.toSet();

    return Semantics(
      container: true,
      child: Card(
        key: const ValueKey<String>('practice-answer-feedback-card'),
        color: theme.colorScheme.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                feedback.remembered
                    ? i18n.t(
                        'inline.ui.pages.practice_session_page.nice_work_02e5d7',
                      )
                    : i18n.t(
                        'inline.ui.pages.practice_session_page.keep_going_0195da',
                      ),
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                feedback.remembered
                    ? i18n.t(
                        'inline.ui.pages.practice_session_page.you_have_this_one_keep_the_momentum_going_0b3817',
                      )
                    : i18n.t(
                        'inline.ui.pages.practice_session_page.tag_the_blocker_and_the_next_round_will_be_more_focused_69a2af',
                      ),
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      feedback.current.word,
                      style: theme.textTheme.titleLarge,
                    ),
                    if (meaning.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(meaning),
                    ],
                  ],
                ),
              ),
              PracticeAnswerCoach(
                i18n: i18n,
                type: _resolvedQuestionType,
                word: feedback.current.word,
                meaning: meaning,
                reasonIds: feedback.weakReasonIds,
                submitted: feedback.objectiveCorrect == null
                    ? null
                    : _objectiveSubmittedAnswer,
              ),
              PracticeQualityControls(
                i18n: i18n,
                quality: feedback.resolvedQuality,
                objectiveCorrect: feedback.objectiveCorrect,
                suggestionLabel: practiceWeakReasonLabel(
                  i18n,
                  feedback.suggestedReason,
                ),
                fromHistory: feedback.fromHistory,
                adviceDecision: feedback.adviceDecision,
                onQuality: (quality) {
                  if (!_isCurrentFeedback(feedback)) return;
                  _updateSession(
                    () => _pendingAnswerFeedback = feedback.copyWith(
                      quality: quality,
                      addToWrongNotebook: !quality.isRemembered,
                      adviceDecision: 'none',
                    ),
                  );
                },
                onAdopt: () {
                  if (!_isCurrentFeedback(feedback)) return;
                  _updateSession(
                    () => _pendingAnswerFeedback = feedback.copyWith(
                      weakReasonIds: {
                        ...feedback.weakReasonIds,
                        feedback.suggestedReason,
                      }.toList(),
                      adviceDecision: 'accepted',
                    ),
                  );
                },
                onIgnore: () {
                  if (!_isCurrentFeedback(feedback)) return;
                  _updateSession(
                    () => _pendingAnswerFeedback = feedback.copyWith(
                      adviceDecision: 'ignored',
                    ),
                  );
                },
              ),
              if (!feedback.remembered) ...<Widget>[
                const SizedBox(height: 12),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    i18n.t(
                      'inline.ui.pages.practice_session_page.add_to_wrong_notebook_9e04fa',
                    ),
                  ),
                  subtitle: Text(
                    i18n.t(
                      'inline.ui.pages.practice_session_page.this_will_persist_to_the_wrong_notebook_and_memory_lanes_54f971',
                    ),
                  ),
                  value: feedback.addToWrongNotebook,
                  onChanged: (value) {
                    if (!_isCurrentFeedback(feedback)) return;
                    _updateSession(() {
                      _pendingAnswerFeedback = feedback.copyWith(
                        addToWrongNotebook: value,
                      );
                    });
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  i18n.t(
                    'inline.ui.pages.practice_session_page.main_blocker_600ac9',
                  ),
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: practiceWeakReasonIds
                      .map(
                        (reasonId) => FilterChip(
                          selected: selectedReasons.contains(reasonId),
                          avatar: Icon(
                            practiceWeakReasonIcon(reasonId),
                            size: 16,
                          ),
                          label: Text(practiceWeakReasonLabel(i18n, reasonId)),
                          onSelected: (selected) {
                            if (!_isCurrentFeedback(feedback)) return;
                            final nextReasons = Set<String>.from(
                              feedback.weakReasonIds,
                            );
                            if (selected) {
                              nextReasons.add(reasonId);
                            } else {
                              nextReasons.remove(reasonId);
                            }
                            _updateSession(() {
                              _pendingAnswerFeedback = feedback.copyWith(
                                adviceDecision: 'modified',
                                weakReasonIds: nextReasons.toList(
                                  growable: false,
                                ),
                              );
                            });
                          },
                        ),
                      )
                      .toList(growable: false),
                ),
                if (_autoAddWeakWordsToTask &&
                    !state.isTaskEntry(feedback.current)) ...<Widget>[
                  const SizedBox(height: 12),
                  Text(
                    i18n.t(
                      'inline.ui.pages.practice_session_page.this_word_will_also_be_added_to_your_task_list_for_follo_12a6c7',
                    ),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: <Widget>[
                  TextButton(
                    onPressed: () {
                      if (!_isCurrentFeedback(feedback)) return;
                      _updateSession(() {
                        _pendingAnswerFeedback = null;
                      });
                    },
                    child: Text(
                      i18n.t(
                        'inline.ui.pages.practice_session_page.back_1b5005',
                      ),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () =>
                        _commitInlineAnswerFeedback(state, feedback),
                    icon: Icon(
                      isLastItem
                          ? Icons.flag_rounded
                          : Icons.navigate_next_rounded,
                    ),
                    label: Text(
                      isLastItem
                          ? i18n.t(
                              'inline.ui.pages.practice_session_page.finish_round_231443',
                            )
                          : i18n.t(
                              'inline.ui.pages.practice_session_page.next_word_21fddc',
                            ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<_PracticeAnswerDecision?> _showAnswerFeedbackDialog(
    AppState state, {
    required WordEntry current,
    required bool remembered,
    List<String> weakReasonIds = const <String>[],
    bool? objectiveCorrect,
    required String suggestedReason,
    required bool fromHistory,
  }) {
    final i18n = AppI18n(state.uiLanguage);
    final meaning = _practiceMeaningForEntry(current);
    final isLastItem = _index + 1 >= _sessionLength;
    final initialReasons = weakReasonIds.isNotEmpty
        ? weakReasonIds
        : (_selectedWeakReasons.isEmpty
              ? const <String>['recall']
              : _selectedWeakReasons.toList(growable: false));
    var quality = AnswerQuality.fromRemembered(remembered);
    var adviceDecision = 'none';
    var addToWrongNotebook = !remembered;
    final selectedReasons = Set<String>.from(initialReasons);
    final type = _resolvedQuestionType;
    final submitted = objectiveCorrect == null
        ? null
        : _objectiveSubmittedAnswer;

    return showDialog<_PracticeAnswerDecision>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            void updateDialog(VoidCallback change) {
              if (!dialogContext.mounted || !_answerConfirmationPending) return;
              setDialogState(change);
            }

            return AlertDialog(
              title: Text(
                remembered
                    ? i18n.t(
                        'inline.ui.pages.practice_session_page.nice_work_02e5d7',
                      )
                    : i18n.t(
                        'inline.ui.pages.practice_session_page.keep_going_0195da',
                      ),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      remembered
                          ? i18n.t(
                              'inline.ui.pages.practice_session_page.you_have_this_one_keep_the_momentum_going_0b3817',
                            )
                          : i18n.t(
                              'inline.ui.pages.practice_session_page.tag_the_blocker_and_the_next_round_will_be_more_focused_69a2af',
                            ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            current.word,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          if (meaning.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 4),
                            Text(meaning),
                          ],
                        ],
                      ),
                    ),
                    PracticeAnswerCoach(
                      i18n: i18n,
                      type: type,
                      word: current.word,
                      meaning: meaning,
                      reasonIds: selectedReasons.toList(),
                      submitted: submitted,
                    ),
                    PracticeQualityControls(
                      i18n: i18n,
                      quality: quality,
                      objectiveCorrect: objectiveCorrect,
                      suggestionLabel: practiceWeakReasonLabel(
                        i18n,
                        suggestedReason,
                      ),
                      fromHistory: fromHistory,
                      adviceDecision: adviceDecision,
                      onQuality: (value) => updateDialog(() {
                        quality = value;
                        remembered = value.isRemembered;
                        addToWrongNotebook = !remembered;
                        adviceDecision = 'none';
                      }),
                      onAdopt: () => updateDialog(() {
                        selectedReasons.add(suggestedReason);
                        adviceDecision = 'accepted';
                      }),
                      onIgnore: () =>
                          updateDialog(() => adviceDecision = 'ignored'),
                    ),
                    if (!remembered) ...<Widget>[
                      const SizedBox(height: 12),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          i18n.t(
                            'inline.ui.pages.practice_session_page.add_to_wrong_notebook_9e04fa',
                          ),
                        ),
                        subtitle: Text(
                          i18n.t(
                            'inline.ui.pages.practice_session_page.this_will_persist_to_the_wrong_notebook_and_memory_lanes_54f971',
                          ),
                        ),
                        value: addToWrongNotebook,
                        onChanged: (value) {
                          updateDialog(() {
                            addToWrongNotebook = value;
                          });
                        },
                      ),
                      const SizedBox(height: 8),
                      Text(
                        i18n.t(
                          'inline.ui.pages.practice_session_page.main_blocker_600ac9',
                        ),
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: practiceWeakReasonIds
                            .map(
                              (reasonId) => FilterChip(
                                selected: selectedReasons.contains(reasonId),
                                avatar: Icon(
                                  practiceWeakReasonIcon(reasonId),
                                  size: 16,
                                ),
                                label: Text(
                                  practiceWeakReasonLabel(i18n, reasonId),
                                ),
                                onSelected: (selected) {
                                  updateDialog(() {
                                    adviceDecision = 'modified';
                                    if (selected) {
                                      selectedReasons.add(reasonId);
                                    } else {
                                      selectedReasons.remove(reasonId);
                                    }
                                  });
                                },
                              ),
                            )
                            .toList(growable: false),
                      ),
                      if (_autoAddWeakWordsToTask &&
                          !state.isTaskEntry(current)) ...<Widget>[
                        const SizedBox(height: 12),
                        Text(
                          i18n.t(
                            'inline.ui.pages.practice_session_page.this_word_will_also_be_added_to_your_task_list_for_follo_12a6c7',
                          ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: Text(
                    i18n.t('inline.ui.pages.practice_session_page.back_1b5005'),
                  ),
                ),
                FilledButton.icon(
                  onPressed: () {
                    Navigator.of(dialogContext).pop(
                      _PracticeAnswerDecision(
                        quality: quality,
                        adviceDecision: remembered ? 'none' : adviceDecision,
                        suggestedReason: suggestedReason,
                        addToWrongNotebook: addToWrongNotebook,
                        weakReasonIds: remembered
                            ? const <String>[]
                            : (selectedReasons.isEmpty
                                  ? const <String>['recall']
                                  : selectedReasons.toList(growable: false)),
                      ),
                    );
                  },
                  icon: Icon(
                    isLastItem
                        ? Icons.flag_rounded
                        : Icons.navigate_next_rounded,
                  ),
                  label: Text(
                    isLastItem
                        ? i18n.t(
                            'inline.ui.pages.practice_session_page.finish_round_231443',
                          )
                        : i18n.t(
                            'inline.ui.pages.practice_session_page.next_word_21fddc',
                          ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _commitInlineAnswerFeedback(
    AppState state,
    _PendingPracticeAnswerFeedback source,
  ) {
    final feedback = _pendingAnswerFeedback;
    if (feedback == null || !_isCurrentFeedback(source)) {
      return;
    }
    _applyAnswerResult(
      state,
      question: feedback.question,
      current: feedback.current,
      remembered: feedback.remembered,
      quality: feedback.resolvedQuality,
      objectiveCorrect: feedback.objectiveCorrect,
      adviceDecision: feedback.adviceDecision,
      suggestedReason: feedback.suggestedReason,
      weakReasonIds: feedback.remembered
          ? const <String>[]
          : (feedback.weakReasonIds.isEmpty
                ? const <String>['recall']
                : feedback.weakReasonIds),
      addToWrongNotebook: feedback.remembered
          ? false
          : feedback.addToWrongNotebook,
    );
  }
}

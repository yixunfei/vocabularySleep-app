import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/module_system/module_id.dart';
import '../../i18n/app_i18n.dart';
import '../../models/indexed_word_entries.dart';
import '../../models/practice_question_type.dart';
import '../../models/answer_quality.dart';
import '../../services/learning/weak_reason_advisor.dart';
import '../../services/learning/practice_content_policy.dart';
import '../../services/learning/practice_round_outcome.dart';
import 'practice_today_plan_card.dart';
import 'practice_notebook_page.dart';
import 'practice_review_page.dart';
import 'practice_result_words_page.dart';
import 'word_detail_page.dart';
import '../wordbook_localization.dart';
import '../widgets/practice_quality_controls.dart';
import '../widgets/practice_answer_coach.dart';
import '../widgets/practice_quality_summary.dart';
import '../../models/practice_session_snapshot.dart';
import '../../models/practice_recovery_context.dart';
import '../../models/practice_recovered_session.dart';
import '../../models/practice_pinned_recovery_checkpoint.dart';
import '../../models/pinned_practice_outcome.dart';
import '../../models/lexicon_practice_content_snapshot_v2.dart';
import '../../services/learning/pinned_practice_session_controller.dart';
import '../../services/learning/pinned_practice_question.dart';
import '../../services/learning/learning_performance_trace.dart';
import '../../models/practice_session_submission.dart';
import '../../models/settings_dto.dart';
import '../../models/word_entry.dart';
import '../../services/app_log_service.dart';
import '../../services/learning/practice_session_engine.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import '../../state/practice_content_provider.dart';
import '../ai/ai_study_entry.dart';
import '../module/module_access.dart';
import '../reading/reading_selection_page.dart';
import '../reading/reading_create_page.dart';
import '../widgets/empty_state_view.dart';
import '../widgets/section_header.dart';
import '../widgets/word_card.dart';
import '../widgets/practice_save_feedback.dart';
import '../widgets/practice_session_preparation_view.dart';
import 'practice_support.dart';
import 'practice_session_launch_page.dart';

part 'practice_session_page_models.dart';
part 'practice_session_page_stage.dart';
part 'practice_session_page_answers.dart';
part 'practice_session_page_pinned.dart';
part 'practice_session_page_pinned_result.dart';
part 'practice_session_page_recovery.dart';
part 'practice_session_page_feedback.dart';
part 'practice_session_page_result.dart';

const int _practiceAnswerTransitionWarnThresholdMs = 120;

class _PracticeSessionShell {
  const _PracticeSessionShell({
    required this.uiLanguage,
    required this.practiceEnabled,
  });

  factory _PracticeSessionShell.fromState(AppState state) {
    return _PracticeSessionShell(
      uiLanguage: state.uiLanguage,
      practiceEnabled: state.isModuleEnabled(ModuleIds.practice),
    );
  }

  final String uiLanguage;
  final bool practiceEnabled;

  @override
  bool operator ==(Object other) {
    return other is _PracticeSessionShell &&
        other.uiLanguage == uiLanguage &&
        other.practiceEnabled == practiceEnabled;
  }

  @override
  int get hashCode => Object.hash(uiLanguage, practiceEnabled);
}

class PracticeSessionPage extends ConsumerStatefulWidget {
  const PracticeSessionPage({
    super.key,
    required this.title,
    required this.words,
    this.subtitle,
    this.shuffle = false,
    this.rotationKey,
    this.rotationSource,
    this.rotationSourceCount,
    this.rotationBatchSize,
    this.rotationCursorAdvance,
    this.recoveredSession,
    this.pinnedSession,
    this.onNextBatch,
    this.initialQuestionType,
  }) : assert(recoveredSession == null || pinnedSession == null);

  factory PracticeSessionPage.pinned(
    PracticePinnedRecoveryCheckpoint saved, {
    VoidCallback? onNextBatch,
  }) {
    if (saved.status == 'abandoned') {
      throw StateError('Abandoned practice cannot resume');
    }
    return PracticeSessionPage(
      key: ValueKey(saved.sessionId),
      title: saved.context.title,
      subtitle: saved.context.subtitle,
      words: const [],
      pinnedSession: saved,
      onNextBatch: onNextBatch,
      shuffle: onNextBatch != null && saved.context.shuffled,
      rotationKey: onNextBatch == null ? null : saved.context.rotationKey,
      rotationSource:
          onNextBatch == null || saved.context.rotationSource == null
          ? null
          : PracticeRoundSource.values.byName(saved.context.rotationSource!),
      rotationSourceCount: onNextBatch == null
          ? null
          : saved.context.rotationSourceCount,
      rotationBatchSize: onNextBatch == null
          ? null
          : saved.context.rotationBatchSize,
      rotationCursorAdvance: onNextBatch == null
          ? null
          : saved.context.rotationCursorAdvance,
    );
  }
  final PracticePinnedRecoveryCheckpoint? pinnedSession;
  final VoidCallback? onNextBatch;
  final PracticeQuestionType? initialQuestionType;

  factory PracticeSessionPage.recovered(PracticeRecoveredSession saved) {
    if (saved.status == 'abandoned') {
      throw StateError('Abandoned practice cannot resume');
    }
    final definition = saved.recoveryContext;
    return PracticeSessionPage(
      title: definition.title,
      words: saved.words,
      subtitle: definition.subtitle,
      shuffle: definition.shuffled,
      rotationKey: definition.rotationKey,
      rotationSource: definition.rotationSource == null
          ? null
          : PracticeRoundSource.values.firstWhere(
              (s) => s.name == definition.rotationSource,
            ),
      rotationSourceCount: definition.rotationSourceCount,
      rotationBatchSize: definition.rotationBatchSize,
      rotationCursorAdvance: definition.rotationCursorAdvance,
      recoveredSession: saved,
    );
  }
  final PracticeRecoveredSession? recoveredSession;

  final String title;
  final List<WordEntry> words;
  final String? subtitle;
  final bool shuffle;
  final String? rotationKey;
  final PracticeRoundSource? rotationSource;
  final int? rotationSourceCount;
  final int? rotationBatchSize;
  final int? rotationCursorAdvance;

  @override
  ConsumerState<PracticeSessionPage> createState() =>
      _PracticeSessionPageState();
}

class _PracticeSessionPageState extends ConsumerState<PracticeSessionPage> {
  final AppLogService _log = AppLogService.instance;
  AppState? _appState;
  PracticeRecoveryContext? _recoveryContext;
  Future<void>? _initialRecoverySave;
  PracticePreparationStatus _preparationStatus =
      PracticePreparationStatus.loading;
  bool _preparingSession = false;
  late PracticeSessionEngine _sessionEngine;
  List<WordEntry> get _sessionWords =>
      _isPinned ? const [] : _sessionEngine.snapshot.words;
  PinnedPracticeSessionController? _pinnedController;
  Future<PinnedPracticeSessionController>? _pinnedOpening;
  PinnedPracticeQuestion? _pinnedQuestion;
  PinnedPracticeOutcome? _pinnedOutcome;
  List<WordEntry> _pinnedRemembered = const [], _pinnedReinforce = const [];
  String? _pinnedLanguage;
  (PinnedPracticeSubset, String, String)? _pinnedFork;
  bool _pinnedForkNavigated = false;
  bool get _isPinned => widget.pinnedSession != null;
  PracticePinnedRecoveryCheckpoint get _pinnedCheckpoint =>
      _pinnedController?.checkpoint ?? widget.pinnedSession!;
  int get _sessionLength => _isPinned
      ? _pinnedCheckpoint.contentSnapshot.length
      : _sessionWords.length;
  String get _sessionId => _isPinned
      ? _pinnedCheckpoint.sessionId
      : _sessionEngine.snapshot.sessionId;
  PracticeQuestionIdentity? get _currentQuestion => _isPinned
      ? (_isCompleted
            ? null
            : PracticeQuestionIdentity(sessionId: _sessionId, index: _index))
      : _sessionEngine.snapshot.currentQuestion;
  IndexedWordEntries? _pendingQueueSource;
  late PracticeContentPolicy _contentPolicy;
  bool _contentPrepared = false;
  final TextEditingController _spellingController = TextEditingController();
  final FocusNode _spellingFocusNode = FocusNode();
  final ScrollController _practiceScrollController = ScrollController();
  final Set<String> _selectedWeakReasons = <String>{};

  int get _index => _isPinned
      ? (_saveAttempt?.question.index ?? _pinnedCheckpoint.cursor)
      : _sessionEngine.snapshot.currentIndex;
  bool _revealed = false;
  bool _hintRevealed = false;
  bool _showHintsByDefault = false;
  bool _savingAnswer = false;
  bool _preparingNextPinnedQuestion = false;
  int? _lastTracedPinnedFrameRevision;
  _PracticeSaveAttempt? _saveAttempt;
  bool _sessionSettingsExpanded = false;
  bool _autoAddWeakWordsToTask = false;
  bool _autoPlayPronunciation = false;
  bool _answerFeedbackDialogEnabled = true;
  bool _sessionPreferencesLoaded = false;
  int _questionRevision = 0;
  bool _answerConfirmationPending = false;

  PracticeQuestionType _questionType = PracticeQuestionType.flashcard;
  List<String> _meaningOptions = const <String>[];
  bool _objectiveAnswered = false;
  bool _objectiveCorrect = false;
  String? _objectiveSubmittedAnswer;
  String? _lastAutoPlayedKey;
  int _autoPronunciationGeneration = 0;
  _PendingPracticeAnswerFeedback? _pendingAnswerFeedback;

  bool get _isCompleted => _isPinned
      ? _pinnedCheckpoint.status == 'completed'
      : _sessionEngine.snapshot.isCompleted;
  bool get _usesInlineAnswerFeedback =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  WordEntry? get _currentWord =>
      _isPinned ? _pinnedQuestion?.word : _sessionEngine.snapshot.currentWord;

  void _updateSession(VoidCallback change) {
    if (mounted) setState(change);
  }

  void _startSessionEngine(List<WordEntry> words, {bool shuffle = false}) {
    final queue = List<WordEntry>.of(words);
    if (shuffle) queue.shuffle();
    _sessionEngine = DefaultPracticeSessionEngine.start(
      sessionId: const Uuid().v4(),
      words: queue,
    );
  }

  @override
  void initState() {
    super.initState();
    if (_isPinned) {
      _recoveryContext = widget.pinnedSession!.context;
    } else if (widget.recoveredSession case final saved?) {
      _restoreSavedSession(saved);
    } else if (widget.words is IndexedWordEntries && widget.words.isNotEmpty) {
      _pendingQueueSource = widget.words as IndexedWordEntries;
      _startSessionEngine(const []);
    } else {
      _startSessionEngine(widget.words, shuffle: widget.shuffle);
    }
    final index = widget.recoveredSession?.contentIndex;
    _rebuildSessionDerivedCaches(
      prepared: index == null ? null : PracticeContentPolicy.fromIndex(index),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_sessionPreferencesLoaded) {
      return;
    }
    final state = ref.read(appStateProvider);
    _appState = state;
    final saved = widget.recoveredSession;
    final savedView = widget.pinnedSession?.view ?? saved?.view;
    final preferences = savedView == null
        ? null
        : PracticeSessionPreferences.fromJsonValue(savedView);
    _autoAddWeakWordsToTask =
        preferences?.autoAddWeakWordsToTask ??
        state.practiceAutoAddWeakWordsToTask;
    _autoPlayPronunciation =
        preferences?.autoPlayPronunciation ??
        state.practiceAutoPlayPronunciation;
    _showHintsByDefault =
        preferences?.showHintsByDefault ?? state.practiceShowHintsByDefault;
    _hintRevealed = _showHintsByDefault;
    _answerFeedbackDialogEnabled =
        preferences?.showAnswerFeedbackDialog ??
        state.practiceShowAnswerFeedbackDialog;
    _questionType =
        preferences?.defaultQuestionType ??
        widget.initialQuestionType ??
        state.practiceDefaultQuestionType;
    _sessionPreferencesLoaded = true;
    _queueInitialRecoverySave();
  }

  @override
  void dispose() {
    // [风险] 不能同步调用 refreshPracticeViews()：dispose 发生在
    // finalizeTree（lockState）期间，同步 bump revision 会让仍在树上、
    // 尚未 unmount 的 ValueListenableBuilder 触发 markNeedsBuild，
    // 抛出 "widget tree was locked"。推迟到锁释放后再通知。
    if (_appState != null) {
      final appState = _appState!;
      final sessionId = _sessionId;
      scheduleMicrotask(() {
        if (_isPinned) {
          unawaited(_closePinnedPage(appState));
          if (!appState.isDisposed) appState.refreshPracticeViews();
          return;
        }
        if (appState.isDisposed) return;
        appState.refreshPracticeViews();
        final preparation = _initialRecoverySave;
        if (preparation != null) {
          unawaited(_pausePreparedSession(appState, sessionId, preparation));
        }
      });
    }
    _spellingController.dispose();
    _spellingFocusNode.dispose();
    _practiceScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shell = ref.watch(
      appStateProvider.select(_PracticeSessionShell.fromState),
    );
    final state = ref.read(appStateProvider);
    final i18n = AppI18n(shell.uiLanguage);
    if (!shell.practiceEnabled) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: ModuleDisabledView(i18n: i18n, moduleId: ModuleIds.practice),
      );
    }
    if (!_isPinned && _sessionWords.isEmpty && _pendingQueueSource == null) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: EmptyStateView(
          icon: Icons.fitness_center_rounded,
          title: i18n.t(
            'inline.ui.pages.practice_session_page.no_words_to_practice_8771b7',
          ),
          message: i18n.t(
            'inline.ui.pages.practice_session_page.prepare_some_words_in_your_library_before_starting_a_ses_bb3330',
          ),
        ),
      );
    }

    if (_isPinned &&
        _pinnedLanguage != null &&
        _pinnedLanguage != shell.uiLanguage &&
        _saveAttempt == null &&
        _preparationStatus == PracticePreparationStatus.ready) {
      scheduleMicrotask(_prepareCurrentQuestion);
    }
    final needsPinnedResult =
        _isPinned && _isCompleted && _pinnedOutcome == null;
    if ((_isPinned || _pendingQueueSource != null || !_isCompleted) &&
        (_preparationStatus != PracticePreparationStatus.ready ||
            needsPinnedResult)) {
      // A route may stay mounted while its module is disabled, then re-enabled.
      if ((_preparationStatus == PracticePreparationStatus.loading ||
              (needsPinnedResult &&
                  _preparationStatus == PracticePreparationStatus.ready)) &&
          _saveAttempt == null &&
          !_pinnedForkNavigated &&
          !_preparingSession) {
        _queueInitialRecoverySave();
      }
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: PracticeSessionPreparationView(
          status:
              needsPinnedResult &&
                  _preparationStatus == PracticePreparationStatus.ready
              ? PracticePreparationStatus.loading
              : _preparationStatus,
          i18n: i18n,
          onRetry: () => unawaited(_prepareSession()),
          onBack: () => Navigator.of(context).maybePop(),
        ),
      );
    }
    final current = _currentWord;
    if (LearningPerformanceTrace.enabled &&
        _isPinned &&
        current != null &&
        _saveAttempt == null &&
        _lastTracedPinnedFrameRevision != _questionRevision) {
      _lastTracedPinnedFrameRevision = _questionRevision;
      LearningPerformanceTrace.instant('pinned.question_build');
      WidgetsBinding.instance.addPostFrameCallback((_) {
        LearningPerformanceTrace.instant('pinned.question_frame');
      });
    }
    final total = _sessionLength;
    final progress = total == 0 ? 0.0 : (_index / total).clamp(0.0, 1.0);
    final dockFlashcardActions =
        current != null &&
        !_isCompleted &&
        _resolvedQuestionType == PracticeQuestionType.flashcard &&
        MediaQuery.sizeOf(context).width <= 600;
    final compactFeedback = dockFlashcardActions
        ? _pendingFeedbackForCurrent(current)
        : null;

    return PopScope(
      canPop: !_savingAnswer || _preparingNextPinnedQuestion,
      child: Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        bottomNavigationBar: dockFlashcardActions && compactFeedback == null
            ? _buildCompactFlashcardActions(context, state, i18n)
            : null,
        body: Column(
          children: [
            if (_saveAttempt != null)
              Flexible(
                child: SingleChildScrollView(
                  child: PracticeSaveFeedback(
                    i18n: i18n,
                    saving: _savingAnswer,
                    preparingNext: _preparingNextPinnedQuestion,
                    onRetry: () => _persistAnswerAttempt(state),
                  ),
                ),
              ),
            Expanded(
              child: ExcludeFocus(
                excluding: _saveAttempt != null,
                child: IgnorePointer(
                  ignoring: _saveAttempt != null,
                  child: ListView(
                    controller: _isPinned ? _practiceScrollController : null,
                    key: compactFeedback == null
                        ? null
                        : const ValueKey('compact-practice-feedback'),
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    children: compactFeedback != null
                        ? [
                            _buildInlineAnswerFeedbackCard(
                              context,
                              state: state,
                              i18n: i18n,
                              feedback: compactFeedback,
                            ),
                          ]
                        : _isCompleted || current == null
                        ? _buildResult(context, i18n)
                        : _buildSession(
                            context,
                            state,
                            i18n,
                            current,
                            total,
                            progress,
                            dockFlashcardActions: dockFlashcardActions,
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  PracticeQuestionType get _resolvedQuestionType {
    if (_isPinned) {
      return _pinnedQuestion?.resolved ?? PracticeQuestionType.flashcard;
    }
    final current = _currentWord;
    if (current == null) {
      return PracticeQuestionType.flashcard;
    }
    if (_questionType == PracticeQuestionType.mixed) {
      final supported = _supportedQuestionTypes(current);
      return supported[_index % supported.length];
    }
    final supported = _supportedQuestionTypes(current);
    if (!supported.contains(_questionType)) {
      return PracticeQuestionType.flashcard;
    }
    return _questionType;
  }

  // Keep all modes selectable so an unavailable mode can explain its fallback.
  List<PracticeQuestionType> get _sessionAvailableQuestionTypes =>
      PracticeQuestionType.values;

  List<PracticeQuestionType> _supportedQuestionTypes(WordEntry word) =>
      _contentPolicy.supported(word);

  bool get _supportsNextBatch =>
      widget.recoveredSession == null &&
      widget.rotationKey != null &&
      widget.rotationSource != null &&
      widget.rotationSourceCount != null &&
      widget.rotationBatchSize != null &&
      widget.rotationBatchSize! > 0 &&
      widget.rotationSourceCount! > 0;

  bool get _rotationCoversWholeSource =>
      _supportsNextBatch &&
      widget.rotationBatchSize! >= widget.rotationSourceCount!;

  bool get _showsNewRoundPrimaryAction =>
      _rotationCoversWholeSource || (!_supportsNextBatch && widget.shuffle);

  void _restart(List<WordEntry> words, {bool shuffle = false}) {
    if (words.isEmpty) {
      return;
    }
    setState(() {
      _startSessionEngine(words, shuffle: shuffle);
      _recoveryContext = null;
      _initialRecoverySave = null;
      _preparationStatus = PracticePreparationStatus.loading;
      _rebuildSessionDerivedCaches();
      _revealed = false;
      _hintRevealed = _showHintsByDefault;
      _pendingAnswerFeedback = null;
    });
    _queueInitialRecoverySave();
  }

  void _restartFromNextBatch(AppState state) {
    if (!_supportsNextBatch) {
      _restart(widget.words, shuffle: widget.shuffle);
      return;
    }
    final sourceWords = state.practiceBatchSourceWords(widget.rotationSource!);
    final nextWords = state.beginPracticeBatch(
      cursorKey: widget.rotationKey!,
      sourceWords: sourceWords,
      batchSize: widget.rotationBatchSize!,
      cursorAdvance: widget.rotationCursorAdvance,
    );
    _restart(nextWords, shuffle: widget.shuffle);
  }

  void _handlePrimaryAction(AppState state) {
    if (_isPinned) {
      if (widget.onNextBatch != null) {
        widget.onNextBatch!();
        return;
      }
      _startPinnedFork(PinnedPracticeSubset.all, widget.title);
      return;
    }
    if (_supportsNextBatch) {
      _restartFromNextBatch(state);
      return;
    }
    _restart(widget.words, shuffle: widget.shuffle);
  }

  IconData get _primaryActionIcon {
    if (_supportsNextBatch) {
      return _rotationCoversWholeSource
          ? Icons.autorenew_rounded
          : Icons.skip_next_rounded;
    }
    return widget.shuffle ? Icons.autorenew_rounded : Icons.replay_rounded;
  }

  String _primaryActionLabel(AppI18n i18n) {
    if (_supportsNextBatch) {
      if (_showsNewRoundPrimaryAction) {
        return i18n.t('inline.ui.pages.practice_session_page.new_round_d12512');
      }
      return i18n.t('inline.ui.pages.practice_session_page.next_batch_b677f3');
    }
    if (_showsNewRoundPrimaryAction) {
      return i18n.t('inline.ui.pages.practice_session_page.new_round_d12512');
    }
    return i18n.t('inline.ui.pages.practice_session_page.restart_8b7fcc');
  }

  void _updatePreparationStatus(PracticePreparationStatus status) {
    setState(() {
      _preparationStatus = status;
      if (status == PracticePreparationStatus.ready) _prepareCurrentQuestion();
    });
  }

  void _prepareCurrentQuestion() {
    if (_isPinned) {
      if (!mounted) return;
      _questionRevision++;
      setState(() => _preparationStatus = PracticePreparationStatus.loading);
      scheduleMicrotask(() => unawaited(_preparePinnedPage()));
      return;
    }
    _resetQuestionPresentation();
  }

  void _resetQuestionPresentation() {
    _questionRevision += 1;
    final current = _currentWord;
    _pendingAnswerFeedback = null;
    _selectedWeakReasons.clear();
    _objectiveAnswered = false;
    _objectiveCorrect = false;
    _objectiveSubmittedAnswer = null;
    _lastAutoPlayedKey = null;
    _spellingController.clear();
    _meaningOptions = const <String>[];
    if (current == null) {
      return;
    }
    if (_resolvedQuestionType == PracticeQuestionType.meaningChoice) {
      _meaningOptions = _isPinned
          ? _pinnedQuestion!.options
          : _buildMeaningOptions(current);
    }
    if (_resolvedQuestionType == PracticeQuestionType.spelling) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            _resolvedQuestionType != PracticeQuestionType.spelling) {
          return;
        }
        _spellingFocusNode.requestFocus();
      });
    }
    _maybeAutoPlayCurrentWord(ref.read(appStateProvider));
  }

  List<String> _buildMeaningOptions(WordEntry current) =>
      _contentPolicy.meaningOptions(current);

  String? _contentNotice(WordEntry word) {
    if (normalizePracticeText(word.displayMeaning).isEmpty) {
      return 'practice.content.missing_meaning';
    }
    if (normalizePracticeText(word.word).isEmpty) {
      return 'practice.content.fallback_spelling';
    }
    final gap = _isPinned
        ? _pinnedQuestion?.gap
        : _contentPolicy.gap(word, _questionType);
    if (gap == PracticeContentGap.distractors) {
      return 'practice.content.fallback_distractors';
    }
    if (gap == PracticeContentGap.spelling) {
      return 'practice.content.fallback_spelling';
    }
    if (_questionType == PracticeQuestionType.mixed &&
        (_isPinned
            ? _pinnedQuestion?.mixedReduced == true
            : _supportedQuestionTypes(word).length < 3)) {
      return 'practice.content.mixed_reduced';
    }
    return null;
  }

  void _submitMeaningChoice(String selectedMeaning) {
    if (_objectiveAnswered) {
      return;
    }
    final current = _currentWord;
    if (current == null) {
      return;
    }
    final isCorrect =
        selectedMeaning.trim() == _practiceMeaningForEntry(current).trim();
    setState(() {
      _objectiveAnswered = true;
      _objectiveCorrect = isCorrect;
      _objectiveSubmittedAnswer = selectedMeaning;
    });
  }

  void _submitSpelling() {
    if (_objectiveAnswered) {
      return;
    }
    final current = _currentWord;
    if (current == null) {
      return;
    }
    setState(() {
      _objectiveAnswered = true;
      _objectiveCorrect = matchesPracticeSpelling(
        _spellingController.text,
        current.word,
      );
      _objectiveSubmittedAnswer = _spellingController.text.trim();
    });
  }

  void _maybeAutoPlayCurrentWord(AppState state, {bool force = false}) {
    if (!_autoPlayPronunciation) {
      return;
    }
    final current = _currentWord;
    if (current == null) {
      return;
    }
    final currentKey = '${_entryKey(current)}:$_index';
    if (!force && _lastAutoPlayedKey == currentKey) {
      return;
    }
    _lastAutoPlayedKey = currentKey;
    final generation = ++_autoPronunciationGeneration;
    final questionRevision = _questionRevision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Controls and question preparation can invalidate this queued request
      // before the next frame, including off/on for the same word and index.
      if (!mounted ||
          !_autoPlayPronunciation ||
          generation != _autoPronunciationGeneration ||
          questionRevision != _questionRevision ||
          _currentWord == null ||
          !state.isModuleEnabled(ModuleIds.practice)) {
        return;
      }
      unawaited(state.previewPronunciation(current.word));
    });
  }

  String _entryKey(WordEntry entry) => entry.stableIdentityKey;

  bool _isSameWord(WordEntry a, WordEntry b) => a.sameEntryAs(b);

  void _rebuildSessionDerivedCaches({PracticeContentPolicy? prepared}) {
    _contentPolicy = prepared ?? PracticeContentPolicy(const []);
    _contentPrepared = prepared != null;
  }

  String _practiceMeaningForEntry(WordEntry entry) =>
      practiceMeaningText(entry);

  void _logAnswerTransitionIfSlow({
    required WordEntry current,
    required bool remembered,
    required int totalElapsedMs,
    required int stateWriteElapsedMs,
    required int prepareElapsedMs,
  }) {
    if (totalElapsedMs < _practiceAnswerTransitionWarnThresholdMs) {
      return;
    }
    _log.w(
      'practice',
      'practice answer transition slow',
      data: <String, Object?>{
        'word': current.word,
        'remembered': remembered,
        'questionType': _resolvedQuestionType.name,
        'elapsedMs': totalElapsedMs,
        'stateWriteElapsedMs': stateWriteElapsedMs,
        'prepareElapsedMs': prepareElapsedMs,
        'sessionIndex': _index,
        'sessionSize': _sessionLength,
      },
    );
  }
}

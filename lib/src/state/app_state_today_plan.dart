part of 'app_state.dart';

extension TodayPlanLaunch on AppState {
  /// Keep the confirmed plan current throughout asynchronous snapshot capture.
  bool Function() todayPlanLaunchGuard(LearningTodayPlan plan) {
    final revisionMatches = practiceRevisionListenable.value == plan.revision;
    final memoryRevision = _practiceStore.wordMemoryProgressRevision;
    final goal = learningGoal;
    return () =>
        revisionMatches &&
        _todayPlanScopeReady &&
        !plan.goalScopeMismatch &&
        plan.wordbookId == selectedWordbook!.id &&
        plan.scopeRevision == _wordsVersion &&
        _sameTodayPlanDay(DateTime.now(), plan.generatedAt) &&
        memoryRevision == _practiceStore.wordMemoryProgressRevision &&
        identical(goal, learningGoal);
  }
}

extension _AppStateTodayPlan on AppState {
  bool get _todayPlanScopeReady =>
      !_disposed &&
      selectedWordbook != null &&
      selectedWordbookLoaded &&
      !busy &&
      !wordbookImportActive &&
      !lexiconMaintenanceActive;

  bool get _todayPlanReady =>
      _todayPlanScopeReady && _practiceSubmissionBarrier == null;

  Future<LearningTodayPlan?> _prepareTodayPlan({DateTime? now}) async {
    if (!_todayPlanReady) return null;
    final book = selectedWordbook!;
    final time = now ?? DateTime.now();
    final scope = _words;
    final version = _wordsVersion;
    final generation = _wordbookLoadGeneration;
    final revision = practiceRevisionListenable.value;
    final memoryRevision = _practiceStore.wordMemoryProgressRevision;
    final goal = learningGoal;
    final events = _pendingPracticeMemoryEvents.toList(growable: false);
    final pendingCounts = <int, int>{};
    for (final event in events) {
      final day = event.createdAt.toLocal();
      if (_sameTodayPlanDay(day, time)) {
        pendingCounts.update(event.wordId, (v) => v + 1, ifAbsent: () => 1);
      }
    }
    bool isCurrent() =>
        _todayPlanReady &&
        selectedWordbook!.id == book.id &&
        identical(_words, scope) &&
        _wordsVersion == version &&
        _wordbookLoadGeneration == generation &&
        practiceRevisionListenable.value == revision &&
        _practiceStore.wordMemoryProgressRevision == memoryRevision &&
        identical(learningGoal, goal) &&
        (now != null || _sameTodayPlanDay(DateTime.now(), time)) &&
        // A flush can remove events without changing the practice revision.
        // Reject that snapshot rather than counting persisted + pending twice.
        listEquals(
          events,
          _pendingPracticeMemoryEvents.toList(growable: false),
        );

    final repository = _practiceRepository;
    final path = repository is DatabasePracticeRepository
        ? repository.databasePath
        : '';
    final request = LearningTodayPlanRequest(
      databasePath: path,
      wordbookId: book.id,
      orderedIds: scope is IndexedWordEntries
          ? scope.orderedIds
          : scope
                .map((word) => word.id)
                .whereType<int>()
                .toList(growable: false),
      progress: _practiceStore.wordMemoryProgressByWordId,
      pendingAnswerCounts: pendingCounts,
      now: time,
      revision: revision,
      scopeRevision: version,
      goal: goal,
    );
    if (!kIsWeb && path.isNotEmpty && path != ':memory:') {
      final plan = await today_preparation.prepareLearningTodayPlan(
        request,
        isCurrent: isCurrent,
      );
      if (plan == null || !isCurrent()) return null;
      if (scope is IndexedWordEntries) return plan;
      // Small loaded scopes already own full entries. Keep their exact content
      // for launch without serializing the entire rich scope into the worker.
      return _restoreLoadedTodayPlanEntries(plan, scope);
    }
    final counts = repository is DatabasePracticeRepository
        ? repository.learningTodayAnswerCounts(book.id, time)
        : <int, int>{};
    return today_preparation.prepareLearningTodayPlan(
      request,
      isCurrent: isCurrent,
      run: (request) => runLearningTodayPlanFromMemory(
        request: request,
        scope: scope,
        committedCounts: counts,
      ),
    );
  }
}

bool _sameTodayPlanDay(DateTime left, DateTime right) =>
    left.year == right.year &&
    left.month == right.month &&
    left.day == right.day;

LearningTodayPlan _restoreLoadedTodayPlanEntries(
  LearningTodayPlan plan,
  List<WordEntry> scope,
) {
  // As in buildLearningTodayPlan, the last entry for a duplicate ID wins.
  final byId = {for (final entry in scope) entry.id: entry};
  return LearningTodayPlan(
    wordbookId: plan.wordbookId,
    generatedAt: plan.generatedAt,
    revision: plan.revision,
    scopeRevision: plan.scopeRevision,
    newCompleted: plan.newCompleted,
    reviewCompleted: plan.reviewCompleted,
    overflowCount: plan.overflowCount,
    goalScopeMismatch: plan.goalScopeMismatch,
    due: [for (final entry in plan.due) byId[entry.id]!],
    fresh: [for (final entry in plan.fresh) byId[entry.id]!],
  );
}

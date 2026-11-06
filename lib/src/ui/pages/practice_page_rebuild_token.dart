part of 'practice_page.dart';

class _PracticePageRebuildToken {
  const _PracticePageRebuildToken({
    required this.uiLanguage,
    required this.practiceEnabled,
    required this.locked,
    required this.selectedWordbookId,
    required this.selectedWordbookName,
    required this.selectedWordbookPath,
    required this.selectedWordbookWordCount,
    required this.selectedWordbookLoaded,
    required this.selectedWordbookRequiresOnDemandLoad,
    required this.wordsVersion,
    required this.wordsLength,
    required this.currentWordIndex,
    required this.searchQuery,
    required this.searchMode,
    required this.wordbookSearchRevision,
    required this.favoritesIdentity,
    required this.favoritesCount,
    required this.taskWordsIdentity,
    required this.taskWordsCount,
    required this.todaySessions,
    required this.todayReviewed,
    required this.todayRemembered,
    required this.totalSessions,
    required this.totalReviewed,
    required this.totalRemembered,
    required this.lastSessionTitle,
    required this.rememberedWordCount,
    required this.weakWordCount,
    required this.sessionHistoryCount,
    required this.latestSessionAt,
    required this.roundSource,
    required this.roundStartMode,
    required this.roundSize,
    required this.roundShuffle,
    required this.roundCollapsed,
  });

  factory _PracticePageRebuildToken.fromState(AppState state) {
    return LearningPerformanceTrace.sync('selector.practice.capture', () {
      final selected = state.selectedWordbook;
      final round = state.practiceRoundSettings;
      return _PracticePageRebuildToken(
        uiLanguage: state.uiLanguage,
        practiceEnabled: state.isModuleEnabled(ModuleIds.practice),
        locked: state.busy || state.wordbookImportActive,
        selectedWordbookId: selected?.id,
        selectedWordbookName: selected?.name ?? '',
        selectedWordbookPath: selected?.path ?? '',
        selectedWordbookWordCount: selected?.wordCount ?? 0,
        selectedWordbookLoaded: state.selectedWordbookLoaded,
        selectedWordbookRequiresOnDemandLoad:
            state.selectedWordbookRequiresOnDemandLoad,
        wordsVersion: state.wordsVersion,
        wordsLength: state.words.length,
        currentWordIndex: state.currentWordIndex,
        searchQuery: state.searchQuery,
        searchMode: state.searchMode,
        wordbookSearchRevision: state.wordbookSearchRevision,
        favoritesIdentity: identityHashCode(state.favorites),
        favoritesCount: state.favorites.length,
        taskWordsIdentity: identityHashCode(state.taskWords),
        taskWordsCount: state.taskWords.length,
        todaySessions: state.practiceTodaySessions,
        todayReviewed: state.practiceTodayReviewed,
        todayRemembered: state.practiceTodayRemembered,
        totalSessions: state.practiceTotalSessions,
        totalReviewed: state.practiceTotalReviewed,
        totalRemembered: state.practiceTotalRemembered,
        lastSessionTitle: state.practiceLastSessionTitle,
        rememberedWordCount: state.practiceRememberedWordCount,
        weakWordCount: state.practiceWeakWordCount,
        sessionHistoryCount: state.practiceSessionHistoryCount,
        latestSessionAt: state.practiceLatestSessionAt,
        roundSource: round.source,
        roundStartMode: round.startMode,
        roundSize: round.roundSize,
        roundShuffle: round.shuffle,
        roundCollapsed: round.collapsed,
      );
    });
  }

  final String uiLanguage;
  final bool practiceEnabled;
  final bool locked;
  final int? selectedWordbookId;
  final String selectedWordbookName;
  final String selectedWordbookPath;
  final int selectedWordbookWordCount;
  final bool selectedWordbookLoaded;
  final bool selectedWordbookRequiresOnDemandLoad;
  final int wordsVersion;
  final int wordsLength;
  final int currentWordIndex;
  final String searchQuery;
  final SearchMode searchMode;
  final int wordbookSearchRevision;
  final int favoritesIdentity;
  final int favoritesCount;
  final int taskWordsIdentity;
  final int taskWordsCount;
  final int todaySessions;
  final int todayReviewed;
  final int todayRemembered;
  final int totalSessions;
  final int totalReviewed;
  final int totalRemembered;
  final String lastSessionTitle;
  final int rememberedWordCount;
  final int weakWordCount;
  final int sessionHistoryCount;
  final DateTime? latestSessionAt;
  final PracticeRoundSource roundSource;
  final PracticeRoundStartMode roundStartMode;
  final int roundSize;
  final bool roundShuffle;
  final bool roundCollapsed;

  @override
  bool operator ==(Object other) {
    return other is _PracticePageRebuildToken &&
        other.uiLanguage == uiLanguage &&
        other.practiceEnabled == practiceEnabled &&
        other.locked == locked &&
        other.selectedWordbookId == selectedWordbookId &&
        other.selectedWordbookName == selectedWordbookName &&
        other.selectedWordbookPath == selectedWordbookPath &&
        other.selectedWordbookWordCount == selectedWordbookWordCount &&
        other.selectedWordbookLoaded == selectedWordbookLoaded &&
        other.selectedWordbookRequiresOnDemandLoad ==
            selectedWordbookRequiresOnDemandLoad &&
        other.wordsVersion == wordsVersion &&
        other.wordsLength == wordsLength &&
        other.currentWordIndex == currentWordIndex &&
        other.searchQuery == searchQuery &&
        other.searchMode == searchMode &&
        other.wordbookSearchRevision == wordbookSearchRevision &&
        other.favoritesIdentity == favoritesIdentity &&
        other.favoritesCount == favoritesCount &&
        other.taskWordsIdentity == taskWordsIdentity &&
        other.taskWordsCount == taskWordsCount &&
        other.todaySessions == todaySessions &&
        other.todayReviewed == todayReviewed &&
        other.todayRemembered == todayRemembered &&
        other.totalSessions == totalSessions &&
        other.totalReviewed == totalReviewed &&
        other.totalRemembered == totalRemembered &&
        other.lastSessionTitle == lastSessionTitle &&
        other.rememberedWordCount == rememberedWordCount &&
        other.weakWordCount == weakWordCount &&
        other.sessionHistoryCount == sessionHistoryCount &&
        other.latestSessionAt == latestSessionAt &&
        other.roundSource == roundSource &&
        other.roundStartMode == roundStartMode &&
        other.roundSize == roundSize &&
        other.roundShuffle == roundShuffle &&
        other.roundCollapsed == roundCollapsed;
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
    uiLanguage,
    practiceEnabled,
    locked,
    selectedWordbookId,
    selectedWordbookName,
    selectedWordbookPath,
    selectedWordbookWordCount,
    selectedWordbookLoaded,
    selectedWordbookRequiresOnDemandLoad,
    wordsVersion,
    wordsLength,
    currentWordIndex,
    searchQuery,
    searchMode,
    wordbookSearchRevision,
    favoritesIdentity,
    favoritesCount,
    taskWordsIdentity,
    taskWordsCount,
    todaySessions,
    todayReviewed,
    todayRemembered,
    totalSessions,
    totalReviewed,
    totalRemembered,
    lastSessionTitle,
    rememberedWordCount,
    weakWordCount,
    sessionHistoryCount,
    latestSessionAt,
    roundSource,
    roundStartMode,
    roundSize,
    roundShuffle,
    roundCollapsed,
  ]);
}

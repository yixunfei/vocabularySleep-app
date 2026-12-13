import 'dart:async';
import '../services/learning/learning_performance_trace.dart';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../core/module_system/module_system.dart';
import '../i18n/app_i18n.dart';
import '../models/ambient_preset.dart';
import '../models/app_home_tab.dart';
import '../models/focus_startup_tab.dart';
import '../models/export_dto.dart';
import '../models/play_config.dart';
import '../models/practice_export_format.dart';
import '../models/practice_persistence_batch.dart';
import '../models/practice_question_type.dart';
import '../models/practice_session_record.dart';
import '../models/practice_recovery_context.dart';
import '../models/practice_recovered_session.dart';
import '../models/practice_pinned_recovery_checkpoint.dart';
import '../models/pinned_practice_outcome.dart';
import '../models/pinned_practice_launch_cursor.dart';
import '../services/learning/pinned_practice_question.dart';
import '../models/lexicon_practice_content_snapshot_v2.dart';
import '../repositories/pinned_practice_content_repository.dart';
import '../repositories/lexicon_edit_repository.dart';
import '../services/lexicon_local_media_draft_v2.dart';
import '../repositories/lexicon_export_repository.dart';
import '../repositories/lexicon_collection_import_repository.dart';
import '../models/lexicon_collection_import_v2.dart';
import '../models/lexicon_wordbook_export_v2.dart';
import '../models/lexicon_edit_draft_v2.dart';
import '../models/lexicon_overlay_v2.dart';
import '../models/lexicon_book_update_v2.dart';
import '../models/lexicon_application_backup_v2.dart';
import '../models/lexicon_restore_preview_v2.dart';
import '../repositories/lexicon_backup_repository.dart';
import '../models/lexicon_book_update_preview_v2.dart';
import '../repositories/lexicon_update_repository.dart';
import '../repositories/lexicon_directory_repository.dart';
import '../services/lexicon_local_directory_v2.dart';
import '../services/learning/pinned_practice_session_controller.dart';
import '../models/practice_session_submission.dart';
import '../models/settings_dto.dart';
import '../models/sleep_daily_log.dart';
import '../models/sleep_plan.dart';
import '../models/sleep_profile.dart';
import '../models/sleep_routine_template.dart';
import '../models/study_startup_tab.dart';
import '../models/study_sense_snapshot.dart';
import '../models/todo_item.dart';
import '../models/user_data_export.dart';
import '../models/weather_snapshot.dart';
import '../models/word_entry.dart';
import '../models/indexed_word_entries.dart';
import '../models/practice_collection_entries.dart';
import '../models/practice_collection_request.dart';
import '../services/learning/practice_collection_preparation.dart';
import '../services/learning/practice_collection_memory_worker.dart';
import '../services/learning/practice_collection_worker.dart';
import '../services/learning/special_collection_worker.dart';
import '../models/word_field.dart';
import '../models/word_memory_progress.dart';
import '../models/wordbook.dart';
import '../repositories/repositories.dart';
import '../repositories/reading_library_store.dart';
import '../services/ambient_service.dart';
import '../services/app_log_service.dart';
import '../services/asr_service.dart';
import '../services/database_service.dart';
import '../services/daily_quote_service.dart';
import '../services/cstcloud_resource_prewarm_service.dart';
import '../services/cstcloud_resource_cache_service.dart';
import '../services/focus_service.dart';
import '../services/memory_algorithm.dart';
import '../services/sleep/sleep_routine_controller.dart';
import '../services/sleep/sleep_support_session_controller.dart';
import '../services/sleep/sleep_day_program.dart';
import '../services/sleep/sleep_sound_controller.dart';
import '../services/sleep/sleep_sound_player.dart';
import '../services/memory_lane_selector.dart';
import '../services/learning/learning_progress_service.dart';
import '../services/learning/learning_scheduler.dart';
import '../services/learning/learning_today_plan.dart';
import '../models/learning_today_plan_request.dart';
import '../services/learning/learning_today_plan_preparation.dart'
    as today_preparation;
import '../services/learning/learning_today_plan_memory_worker.dart';
import '../services/learning/practice_answer_draft.dart';
import '../services/learning/practice_session_writer.dart';
import '../models/learning_goal.dart';
import '../models/learning_activity_summary.dart';
import '../services/online_ambient_catalog_service.dart';
import '../services/playback_service.dart';
import '../services/settings_service.dart';
import '../services/weather_service.dart';
import '../services/wordbook_query_worker.dart';
import 'playback_store.dart';
import 'practice_store.dart';
import 'wordbook_import_store.dart';
import 'wordbook_load_store.dart';
import 'wordbook_search_store.dart';
import 'wordbook_page_cursor_store.dart';
import 'weather_store.dart';
import 'test_mode_store.dart';
import 'startup_store.dart';
import '../utils/search_text_normalizer.dart' as search_text;

part 'app_state_practice.dart';
part 'app_state_today_plan.dart';
part 'app_state_collections.dart';
part 'app_state_special_collections.dart';
part 'app_state_practice_persistence.dart';
part 'app_state_practice_commit.dart';
part 'app_state_practice_recovery.dart';
part 'app_state_pinned_practice.dart';
part 'app_state_lexicon_edit.dart';
part 'app_state_lexicon_export.dart';
part 'app_state_lexicon_update.dart';
part 'app_state_lexicon_directory.dart';
part 'app_state_lexicon_backup.dart';
part 'app_state_playback.dart';
part 'app_state_startup.dart';
part 'app_state_sleep.dart';
part 'app_state_wordbook.dart';
part 'app_state_word_details.dart';
part 'app_state_ambient.dart';
part 'app_state_asr.dart';
part 'app_state_weather.dart';
part 'app_state_export.dart';
part 'app_state_reading.dart';

class PronunciationComparison {
  const PronunciationComparison({
    required this.isCorrect,
    required this.similarity,
    required this.differences,
  });

  final bool isCorrect;
  final double similarity;
  final List<String> differences;
}

enum SearchMode { all, word, meaning, fuzzy }

class _PendingPracticeMemoryEvent {
  const _PendingPracticeMemoryEvent({
    required this.wordId,
    required this.eventKind,
    required this.quality,
    required this.weakReasonIds,
    required this.sessionTitle,
    required this.createdAt,
  });

  final int wordId;
  final String eventKind;
  final int quality;
  final List<String> weakReasonIds;
  final String sessionTitle;
  final DateTime createdAt;
}

class AppState extends ChangeNotifier with WidgetsBindingObserver {
  static const int _practiceSessionHistoryLimit = practiceSessionHistoryLimit;
  static const int _startupEagerWordLoadLimit = 1500;
  static const int _maxHydratedWordCacheEntries = 64;
  // Progress rows are tiny compared with WordEntry details, but an app can
  // visit many wordbooks in one process. Keep the cross-wordbook index bounded.
  static const int _maxMemoryProgressIndexEntries = 30000;
  static const Duration _playbackProgressPersistDebounce = Duration(seconds: 2);
  static const Duration _practiceDashboardPersistDebounce = Duration(
    milliseconds: 800,
  );
  static const Duration _practiceAnswerPersistDebounce = Duration(
    milliseconds: 600,
  );

  static String _resolveSystemUiLanguage() {
    final locale = PlatformDispatcher.instance.locale;
    final languageCode = locale.languageCode.trim();
    if (languageCode.isNotEmpty) {
      return AppI18n.normalizeLanguageCode(languageCode);
    }
    return AppI18n.normalizeLanguageCode(locale.toLanguageTag());
  }

  AppState({
    required AppDatabaseService database,
    required SettingsService settings,
    required PlaybackService playback,
    required AmbientService ambient,
    required AsrServiceContract asr,
    required FocusService focusService,
    MaintenanceRepository? maintenanceRepository,
    WordbookRepository? wordbookRepository,
    PracticeRepository? practiceRepository,
    AmbientRepository? ambientRepository,
    SleepRepository? sleepRepository,
    CstCloudResourcePrewarmService? remoteResourcePrewarm,
    WeatherService? weatherService,
    WeatherStore? weatherStore,
    TestModeStore? testModeStore,
    StartupStore? startupStore,
    PracticeStore? practiceStore,
    PlaybackStore? playbackStore,
    WordbookImportStore? wordbookImportStore,
    WordbookLoadStore? wordbookLoadStore,
    DailyQuoteService? dailyQuoteService,
  }) : _database = database,
       _maintenanceRepository =
           maintenanceRepository ?? DatabaseMaintenanceRepository(database),
       _wordbookRepository =
           wordbookRepository ?? DatabaseWordbookRepository(database),
       _practiceRepository =
           practiceRepository ?? DatabasePracticeRepository(database),
       _ambientRepository =
           ambientRepository ?? DatabaseAmbientRepository(database),
       _sleepRepository =
           sleepRepository ??
           SettingsStoreSleepRepository(
             DatabaseSettingsStoreRepository(database),
           ),
       _settings = settings,
       _playback = playback,
       _ambient = ambient,
       _asr = asr,
       _focusService = focusService,
       _remoteResourcePrewarm = remoteResourcePrewarm,
       _weatherService = weatherService ?? WeatherService(),
       _dailyQuoteService = dailyQuoteService ?? DailyQuoteService(),
       _practiceStore = practiceStore ?? PracticeStore(),
       _playbackStore = playbackStore ?? PlaybackStore(),
       _wordbookImportStore = wordbookImportStore ?? WordbookImportStore(),
       _wordbookLoadStore = wordbookLoadStore ?? WordbookLoadStore() {
    _weatherStore =
        weatherStore ??
        WeatherStore(
          settings: settings,
          weatherService: _weatherService,
          log: _log,
        );
    _ownsWeatherStore = weatherStore == null;
    _weatherStore.addListener(_onWeatherStoreChanged);
    _testModeStore = testModeStore ?? TestModeStore(settings: settings);
    _ownsTestModeStore = testModeStore == null;
    _testModeStore.addListener(_onTestModeStoreChanged);
    _startupStore = startupStore ?? StartupStore(settings: settings);
    _ownsStartupStore = startupStore == null;
    _startupStore.addListener(_onStartupStoreChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  final AppDatabaseService _database;
  final MaintenanceRepository _maintenanceRepository;
  final WordbookRepository _wordbookRepository;
  final PracticeRepository _practiceRepository;
  final AmbientRepository _ambientRepository;
  final SleepRepository _sleepRepository;
  final SettingsService _settings;
  final PlaybackService _playback;
  final AmbientService _ambient;
  final AsrServiceContract _asr;
  final FocusService _focusService;
  final CstCloudResourcePrewarmService? _remoteResourcePrewarm;
  final WeatherService _weatherService;
  final DailyQuoteService _dailyQuoteService;
  final AppLogService _log = AppLogService.instance;
  final OnlineAmbientCatalogService _onlineAmbientCatalogService =
      OnlineAmbientCatalogService();
  final Uuid _uuid = const Uuid();
  PracticeSessionWriter? _practiceWriter;
  Completer<void>? _practiceSubmissionBarrier;
  bool _lexiconUpdateActive = false;
  bool _lexiconBackupActive = false;
  bool _lexiconRestartRequired = false;
  (int, int?, bool)? _lexiconUpdateFocus;
  Future<void>? _specialCollectionSync;
  int _specialCollectionRequest = 0;
  final List<VoidCallback> _deferredPracticeMutations = [];
  final Map<String, String> _registeredPracticeSessions = {};
  PracticeRecoveryContext? _registeredRecoveryContext;
  bool _practiceDashboardLoaded = false;
  late final WeatherStore _weatherStore;
  late final bool _ownsWeatherStore;
  late final TestModeStore _testModeStore;
  late final bool _ownsTestModeStore;
  late final StartupStore _startupStore;
  late final bool _ownsStartupStore;
  final PracticeStore _practiceStore;
  final PlaybackStore _playbackStore;
  final WordbookImportStore _wordbookImportStore;
  final WordbookLoadStore _wordbookLoadStore;
  final WordbookSearchStore _wordbookSearchStore = WordbookSearchStore();
  Future<void>? _wordbookSearchRunner;
  Timer? _playbackProgressPersistTimer;
  Timer? _practiceDashboardPersistTimer;
  Timer? _practiceAnswerPersistTimer;
  bool _playbackProgressPersistPending = false;
  bool _practiceDashboardPersistPending = false;
  final Map<int, WordMemoryProgress> _pendingPracticeProgressByWordId =
      <int, WordMemoryProgress>{};
  // Queue (ListQueue) gives O(1) removeFirst; List.removeAt(0) is O(n) and
  // would run once per persisted event inside the answer flush loop.
  final Queue<_PendingPracticeMemoryEvent> _pendingPracticeMemoryEvents =
      ListQueue<_PendingPracticeMemoryEvent>();
  final LinkedHashMap<int, WordMemoryProgress?> _memoryProgressIndex =
      LinkedHashMap<int, WordMemoryProgress?>();
  bool _disposed = false;
  int _pronunciationPreviewGeneration = 0;
  bool _studySpeechReplayActive = false;
  int _ambientSyncGeneration = 0;

  FocusService get focusService => _focusService;

  bool _initializing = false;
  bool _initialized = false;
  bool _busy = false;
  String? _busyMessageKey;
  Map<String, Object?> _busyMessageParams = const <String, Object?>{};
  String? _busyDetail;
  double? _busyProgress;
  List<AmbientPreset> _ambientPresets = const <AmbientPreset>[];
  String? _message;
  Map<String, Object?> _messageParams = const <String, Object?>{};

  PlayConfig _config = PlayConfig.defaults;
  List<Wordbook> _wordbooks = <Wordbook>[];
  Wordbook? _selectedWordbook;
  List<WordEntry> _words = <WordEntry>[];
  int? _loadedWordbookId;
  int _wordbookLoadGeneration = 0;
  int? _wordbookLoadBusyGeneration;
  ({int wordbookId, int generation, Future<Wordbook?> result})?
  _pendingSelectedWordbookLoad;
  int _currentWordIndex = 0;
  WordEntry? _transientCurrentWord;
  String _searchQuery = '';
  SearchMode _searchMode = SearchMode.all;
  Set<String> _favorites = <String>{};
  Set<String> _taskWords = <String>{};
  Set<String> _rememberedWords = <String>{};
  String _uiLanguage = _resolveSystemUiLanguage();
  bool _uiLanguageFollowsSystem = true;
  bool _firstRunSetupCompleted = false;
  ModuleToggleState _moduleToggleState = ModuleToggleState.defaults;
  ToolboxLayoutState _toolboxLayoutState = ToolboxLayoutState.defaults;
  bool _bottomNavigationAutoHideEnabled = false;
  bool _remotePrewarmActive = false;
  bool _remotePrewarmCompleted = false;
  bool _remotePrewarmFailed = false;
  int _remotePrewarmCompletedCount = 0;
  int _remotePrewarmTotalCount = 0;
  String _remotePrewarmCurrentLabel = '';
  CstCloudResourcePrewarmCancellation? _remotePrewarmCancellation;
  String? _lastBackupPath;
  bool _sleepLoading = false;
  SleepProfile? _sleepProfile;
  SleepPlan? _sleepCurrentPlan;
  SleepDashboardState _sleepDashboardState = const SleepDashboardState();
  SleepAssessmentDraftState _sleepAssessmentDraft =
      const SleepAssessmentDraftState();
  bool _sleepAssessmentDraftDirty = false;
  final SleepRoutineController _sleepRoutineController =
      SleepRoutineController();
  final SleepSoundController _sleepSoundController = SleepSoundController(
    playerFactory: SleepLoopSoundPlayer.new,
  );
  late final SleepSupportSessionController _sleepSupportSessionController =
      SleepSupportSessionController(
        saveEvent: (event) async {
          saveSleepNightEvent(event);
        },
      );
  SleepRoutineRunnerState get _sleepRoutineRunnerState =>
      _sleepRoutineController.value;
  SleepNightRescueState _sleepNightRescueState = const SleepNightRescueState();
  List<SleepDailyLog> _sleepDailyLogs = const [];
  List<SleepNightEvent> _sleepNightEvents = const [];
  List<SleepThoughtEntry> _sleepThoughtEntries = const [];
  List<SleepRoutineTemplate> _sleepRoutineTemplates = const [];
  SleepProgramProgress? _sleepProgramProgress;

  // Ambient sync debounce to prevent race conditions from rapid state changes
  Timer? _ambientSyncDebounceTimer;

  int _wordsVersion = 0;
  List<WordEntry>? _visibleWordsCache;
  int _visibleWordsCacheVersion = -1;
  String _visibleWordsCacheQuery = '';
  SearchMode _visibleWordsCacheMode = SearchMode.all;
  // Deferred large books are paged synchronously by the library surface.
  // Keep a small LRU of already-read pages so unrelated state notifications
  // do not issue the same SQLite query again on the UI isolate.
  static const int _maxVisibleWordsPageSize = 100;
  static const int _maxDeferredWordbookPageCacheEntries = 8;
  static const int _maxDeferredWordbookPageCacheWords = 240;
  final LinkedHashMap<String, List<WordEntry>> _deferredWordbookPageCache =
      LinkedHashMap<String, List<WordEntry>>();
  final Set<String> _deferredWordbookPageCompleteKeys = <String>{};
  final _deferredWordbookCursors = WordbookPageCursorStore();
  String _visibleWordCountCacheSignature = '';
  int? _visibleWordCountCacheValue;

  // [性能] _words 的 id → index 索引，惰性构建，随 _wordsVersion 失效。
  // 将热路径 _indexOfWordEntry 对主词表的查找从 O(n) 降为 O(1)。
  Map<int, int>? _wordsIdIndex;
  int _wordsIdIndexVersion = -1;

  // [性能] currentWord 结果缓存：
  // 该 getter 会在每次 notifyListeners 时被所有存活页面的 rebuild token 重算，
  // 内部又依赖 O(n) 的 _indexOfWordEntry。按影响其结果的关键输入做签名比较，
  // 未变化时直接返回缓存，避免跨页面的重复 O(n) 计算。
  bool _currentWordCacheValid = false;
  WordEntry? _currentWordCacheValue;
  int _currentWordCacheWordsVersion = -1;
  int _currentWordCacheIndex = -1;
  WordEntry? _currentWordCacheTransient;
  String _currentWordCacheQuery = '';
  SearchMode _currentWordCacheMode = SearchMode.all;
  int? _currentWordCacheWordbookId;

  // Practice dashboard collections are read repeatedly by several cards during
  // one AppState notification. Cache them by the immutable wordbook version
  // and the practice collections' identities so a 12k-word scan happens once.
  List<WordEntry>? _practiceTaskEntriesCache;
  List<WordEntry>? _practiceFavoriteEntriesCache;
  int _practiceCollectionWordsVersion = -1;
  int _practiceCollectionTaskIdentity = 0;
  int _practiceCollectionFavoriteIdentity = 0;
  List<WordEntry>? _practiceRememberedEntriesCache;
  List<WordEntry>? _practiceWeakEntriesCache;
  List<WordEntry>? _practiceWrongNotebookEntriesCache;
  int _practiceDerivedWordsVersion = -1;
  int _practiceDerivedMemoryIdentity = 0;
  int _practiceDerivedMemoryRevision = -1;
  int _practiceDerivedRememberedIdentity = 0;
  int _practiceDerivedWeakIdentity = 0;
  int _practiceDerivedLegacyRememberedIdentity = 0;

  // Large wordbooks keep lite rows in _words. Hydrated details are retained in
  // a small LRU so playback can serve the current card without replacing and
  // copying the full word list on every word change.
  // LinkedHashMap keyed LRU: removing and reinserting a key moves it to the
  // most-recent position, and the first key is always the least recently used.
  // Both touch and evict are O(1); the previous Map + List order tracker made
  // every cache hit O(n) via List.remove/removeAt(0).
  final LinkedHashMap<String, WordEntry> _hydratedWordCache =
      LinkedHashMap<String, WordEntry>();
  final _pendingWordDetails = <String, Future<WordEntry>>{};
  int _wordDetailsGeneration = 0;
  int _wordSelectionGeneration = 0;
  bool _wordDetailsPrimeRequested = false;
  Future<void>? _wordDetailsPrimeRunner;

  bool get initializing => _initializing;
  bool get initialized => _initialized;
  bool get busy => _busy || _lexiconUpdateActive || lexiconMaintenanceActive;
  String? get busyMessageKey => _busyMessageKey;
  String? get busyMessage {
    final key = _busyMessageKey;
    if (!_busy || key == null || key.trim().isEmpty) return null;
    return AppI18n(_uiLanguage).t(key, params: _busyMessageParams);
  }

  String? get busyDetail => _busy ? _busyDetail : null;
  double? get busyProgress => _busy ? _busyProgress : null;
  bool get wordbookImportActive => _wordbookImportStore.value.active;
  String get wordbookImportName => _wordbookImportStore.value.name;
  int get wordbookImportProcessedEntries =>
      _wordbookImportStore.value.processedEntries;
  int? get wordbookImportTotalEntries =>
      _wordbookImportStore.value.totalEntries;
  double? get wordbookImportProgress => _wordbookImportStore.value.progress;
  ValueListenable<WordbookImportProgressSnapshot>
  get wordbookImportListenable => _wordbookImportStore;
  ValueListenable<WordbookLoadProgressSnapshot> get wordbookLoadListenable =>
      _wordbookLoadStore;

  String? get error {
    final key = _message;
    if (key == null || key.trim().isEmpty) return null;
    return AppI18n(_uiLanguage).t(key, params: _messageParams);
  }

  PlayConfig get config => _config;
  List<Wordbook> get wordbooks => _wordbooks;
  Wordbook? get selectedWordbook => _selectedWordbook;
  List<WordEntry> get words => _words;
  bool get selectedWordbookLoaded =>
      _selectedWordbook != null && _loadedWordbookId == _selectedWordbook!.id;
  bool get selectedWordbookRequiresOnDemandLoad =>
      _selectedWordbook != null &&
      !selectedWordbookLoaded &&
      _selectedWordbook!.wordCount > 0;
  int get currentWordIndex => _currentWordIndex;
  int get wordsVersion => _wordsVersion;
  bool get isPlaying => _playbackStore.isPlaying;
  bool get isPaused => _playbackStore.isPaused;
  int get currentUnit => _playbackStore.currentUnit;
  int get totalUnits => _playbackStore.totalUnits;
  PlayUnit? get activeUnit => _playbackStore.activeUnit;
  ValueListenable<PlaybackUnitProgress> get playbackUnitProgressListenable =>
      _playbackStore.unitProgress;
  ValueListenable<int> get playbackRevisionListenable =>
      _playbackStore.revision;
  ValueListenable<int> get practiceRevisionListenable =>
      _practiceStore.revision;
  int? get playingWordbookId => _playbackStore.playingWordbookId;
  String? get playingWordbookName => _playbackStore.playingWordbookName;
  String? get playingWord => _playbackStore.playingWord;
  bool get isPlayingDifferentWordbook =>
      _playbackStore.isPlaying &&
      _playbackStore.playingWordbookId != null &&
      _selectedWordbook?.id != _playbackStore.playingWordbookId;
  Set<String> get favorites => _favorites;
  Set<String> get taskWords => _taskWords;
  bool isFavoriteEntry(WordEntry entry) =>
      _favorites.contains(entry.collectionReferenceKey);
  bool isTaskEntry(WordEntry entry) =>
      _taskWords.contains(entry.collectionReferenceKey);
  String get searchQuery => _searchQuery;
  SearchMode get searchMode => _searchMode;
  bool get wordbookSearchInProgress =>
      _currentWordbookSearchSnapshot?.loading ?? false;
  int get wordbookSearchRevision => _wordbookSearchStore.revision;
  String get uiLanguage => _uiLanguage;
  bool get uiLanguageFollowsSystem => _uiLanguageFollowsSystem;
  bool get firstRunSetupCompleted => _firstRunSetupCompleted;
  ModuleToggleState get moduleToggleState => _moduleToggleState;
  ToolboxLayoutState get toolboxLayoutState => _toolboxLayoutState;
  AppHomeTab get startupPage => _startupStore.startupPage;
  FocusStartupTab get focusStartupTab => _startupStore.focusStartupTab;
  StudyStartupTab get studyStartupTab => _startupStore.studyStartupTab;
  bool get weatherEnabled => _weatherStore.enabled;
  WeatherSnapshot? get weatherSnapshot => _weatherStore.snapshot;
  bool get weatherLoading => _weatherStore.loading;
  bool get startupTodoPromptEnabled => _startupStore.startupTodoPromptEnabled;
  bool get todoSystemRemindersEnabled =>
      _focusService.todoSystemRemindersEnabled;
  bool get toolboxAutoAdjustSystemVolumeEnabled =>
      _settings.loadToolboxAutoAdjustSystemVolumeEnabled();
  bool get bottomNavigationAutoHideEnabled => _bottomNavigationAutoHideEnabled;
  bool get shouldShowStartupTodoPromptToday =>
      _startupStore.startupTodoPromptEnabled &&
      _startupStore.startupTodoPromptSuppressedDate != _todayDateKey();
  String? get startupDailyQuote =>
      _startupStore.startupDailyQuoteDateKey == _todayDateKey()
      ? _startupStore.startupDailyQuote
      : null;
  bool get startupDailyQuoteLoading => _startupStore.startupDailyQuoteLoading;
  bool get remotePrewarmActive => _remotePrewarmActive;
  bool get remotePrewarmCompleted => _remotePrewarmCompleted;
  bool get remotePrewarmFailed => _remotePrewarmFailed;
  int get remotePrewarmCompletedCount => _remotePrewarmCompletedCount;
  int get remotePrewarmTotalCount => _remotePrewarmTotalCount;
  String get remotePrewarmCurrentLabel => _remotePrewarmCurrentLabel;
  double get remotePrewarmProgress => _remotePrewarmTotalCount <= 0
      ? 0
      : (_remotePrewarmCompletedCount / _remotePrewarmTotalCount).clamp(
          0.0,
          1.0,
        );
  bool get sleepLoading => _sleepLoading;
  SleepProfile? get sleepProfile => _sleepProfile;
  SleepPlan? get sleepCurrentPlan => _sleepCurrentPlan;
  SleepDashboardState get sleepDashboardState => _sleepDashboardState;
  SleepAssessmentDraftState get sleepAssessmentDraft => _sleepAssessmentDraft;
  SleepRoutineRunnerState get sleepRoutineRunnerState =>
      _sleepRoutineRunnerState;
  SleepRoutineController get sleepRoutineController => _sleepRoutineController;
  SleepSoundController get sleepSoundController => _sleepSoundController;
  SleepSupportSessionController get sleepSupportSessionController =>
      _sleepSupportSessionController;
  SleepNightRescueState get sleepNightRescueState => _sleepNightRescueState;
  List<SleepDailyLog> get sleepDailyLogs => _sleepDailyLogs;
  List<SleepNightEvent> get sleepNightEvents => _sleepNightEvents;
  List<SleepThoughtEntry> get sleepThoughtEntries => _sleepThoughtEntries;
  List<SleepRoutineTemplate> get sleepRoutineTemplates =>
      _sleepRoutineTemplates;
  SleepProgramProgress? get sleepProgramProgress => _sleepProgramProgress;
  SleepDailyLog? get latestSleepDailyLog => _sleepDailyLogs.firstOrNull;
  SleepRoutineStep? get currentSleepRoutineStep {
    final template = activeSleepRoutineTemplate;
    final index = _sleepRoutineRunnerState.currentStepIndex;
    if (template == null || index < 0 || index >= template.steps.length) {
      return null;
    }
    return template.steps[index];
  }

  double get sleepRoutineProgress {
    final template = activeSleepRoutineTemplate;
    if (template == null || template.steps.isEmpty) {
      return 0;
    }
    return ((_sleepRoutineRunnerState.currentStepIndex + 1) /
            template.steps.length)
        .clamp(0.0, 1.0);
  }

  SleepRoutineTemplate? get activeSleepRoutineTemplate {
    final activeId = _sleepRoutineRunnerState.activeTemplateId;
    if (activeId != null) {
      for (final template in _sleepRoutineTemplates) {
        if (template.id == activeId) {
          return template;
        }
      }
    }
    return _sleepRoutineTemplates.firstOrNull;
  }

  List<TodoItem> get todayActiveTodos {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final tomorrowStart = todayStart.add(const Duration(days: 1));
    return _focusService
        .getTodos()
        .where(
          (item) =>
              !item.completed &&
              !item.isDeferred &&
              item.dueAt != null &&
              !item.dueAt!.isBefore(todayStart) &&
              item.dueAt!.isBefore(tomorrowStart),
        )
        .toList(growable: false);
  }

  String get uiLanguageSelection =>
      _uiLanguageFollowsSystem ? SettingsService.uiLanguageSystem : _uiLanguage;
  bool get testModeEnabled => _testModeStore.enabled;
  bool get testModeRevealed => _testModeStore.revealed;
  bool get testModeHintRevealed => _testModeStore.hintRevealed;
  String? get lastBackupPath => _lastBackupPath;
  int get practiceTodaySessions => _practiceStore.todaySessions;
  int get practiceTodayReviewed => _practiceStore.todayReviewed;
  int get practiceTodayRemembered => _practiceStore.todayRemembered;
  int get practiceTotalSessions => _practiceStore.totalSessions;
  int get practiceTotalReviewed => _practiceStore.totalReviewed;
  int get practiceTotalRemembered => _practiceStore.totalRemembered;
  String get practiceLastSessionTitle => _practiceStore.lastSessionTitle;
  List<String> get practiceRememberedWords =>
      _practiceDisplayWords(_practiceStore.rememberedWords);
  List<String> get practiceWeakWords =>
      _practiceDisplayWords(_practiceStore.weakWords);
  int get practiceRememberedWordCount => _practiceStore.rememberedWords.length;
  int get practiceWeakWordCount => _practiceStore.weakWords.length;
  int get practiceSessionHistoryCount => _practiceStore.sessionHistory.length;
  DateTime? get practiceLatestSessionAt =>
      _practiceStore.sessionHistory.firstOrNull?.practicedAt;
  List<PracticeSessionRecord> get practiceSessionHistory =>
      List<PracticeSessionRecord>.unmodifiable(_practiceStore.sessionHistory);
  bool get supportsPinnedPracticeContent =>
      _wordbookRepository is PinnedPracticeContentRepository;

  bool canExportLexiconBook(int wordbookId) {
    final repository = _wordbookRepository;
    return !_disposed &&
        repository is LexiconExportRepository &&
        (repository as LexiconExportRepository).canExportCanonicalBook(
          wordbookId,
        );
  }

  bool get lexiconBookUpdateActive => _lexiconUpdateActive;
  bool get supportsLexiconBackup =>
      _wordbookRepository is LexiconBackupRepository;
  bool get canRestoreLexiconOnRestart =>
      _wordbookRepository is LexiconBackupRepository &&
      (_wordbookRepository as LexiconBackupRepository).canRestoreOnRestart;
  bool get lexiconRestartRequired => _lexiconRestartRequired;
  bool get lexiconMaintenanceActive =>
      _lexiconBackupActive || _lexiconRestartRequired;

  int? lexiconBookGeneration(int wordbookId) {
    final repository = _wordbookRepository;
    return !_disposed && repository is LexiconUpdateRepository
        ? (repository as LexiconUpdateRepository).canonicalBookGeneration(
            wordbookId,
          )
        : null;
  }

  bool get practiceAutoAddWeakWordsToTask =>
      _practiceStore.autoAddWeakWordsToTask;
  bool get practiceAutoPlayPronunciation =>
      _practiceStore.autoPlayPronunciation;
  bool get practiceShowHintsByDefault => _practiceStore.showHintsByDefault;
  bool get practiceShowAnswerFeedbackDialog =>
      _practiceStore.showAnswerFeedbackDialog;
  PracticeQuestionType get practiceDefaultQuestionType =>
      _practiceStore.defaultQuestionType;
  PracticeRoundSettings get practiceRoundSettings =>
      _practiceStore.roundSettings;
  int? get pendingTodoReminderLaunchId =>
      _startupStore.pendingTodoReminderLaunchId;
  List<WordEntry> get practiceWrongNotebookEntries {
    _ensurePracticeDerivedEntriesCache();
    return _practiceWrongNotebookEntriesCache!;
  }

  List<WordEntry> get practiceTaskEntries =>
      _practiceTaskEntriesForWords(_words);

  Future<PracticeCollectionEntries?> practiceCollectionsAsync() =>
      _preparePracticeCollections();

  List<WordEntry> get practiceFavoriteEntries =>
      _practiceFavoriteEntriesForWords(_words);

  double get practiceTodayAccuracy => _practiceStore.todayReviewed <= 0
      ? 0
      : (_practiceStore.todayRemembered / _practiceStore.todayReviewed).clamp(
          0.0,
          1.0,
        );
  double get practiceTotalAccuracy => _practiceStore.totalReviewed <= 0
      ? 0
      : (_practiceStore.totalRemembered / _practiceStore.totalReviewed).clamp(
          0.0,
          1.0,
        );

  // [风险] 学习派生层（PLAN_467）：只读聚合，内部调用纯服务
  // （DefaultLearningProgressService / Sm2LearningScheduler），输入
  // _practiceStore 同源数据，不写任何状态、不发通知、不改判题/调度/SM-2。
  // 这些是按需派生：UI 触发时才计算，不要在 build/notify 链路每帧调用。
  static const DefaultLearningProgressService _learningProgressService =
      DefaultLearningProgressService();
  static const Sm2LearningScheduler _learningScheduler = Sm2LearningScheduler();

  /// 全局学习进度报告（只读派生）。
  ///
  /// 范围取「已跟踪进度的词」与「当前词本的词」的并集 id：已跟踪词
  /// 即使不在当前词本也计入词道分布/到期统计。学习习惯按全局已提交日，
  /// 未完成会话的答案也计入，不要求完成整轮才更新连续天数。
  LearningProgressReport get learningProgressReport {
    final now = DateTime.now();
    final scopeIds = <int>{
      ..._practiceStore.wordMemoryProgressByWordId.keys.where((id) => id > 0),
      ..._wordIdsFor(_words),
    }.toList(growable: false);
    return _learningProgressService.buildReport(
      scopeWordIds: scopeIds,
      progressByWordId: _practiceStore.wordMemoryProgressByWordId,
      sessionHistory: _practiceStore.sessionHistory,
      activity: _learningActivityAt(now),
      now: now,
    );
  }

  /// Goal counters share today's whole-book scope, independent of search.
  /// A fixed goal on another/unloaded book has no report, rather than a false 0.
  /// Learning-habit counters remain global.
  LearningProgressReport? get learningGoalProgressReport {
    final scopeId = learningGoal?.scopeWordbookId;
    if (scopeId != null && scopeId != selectedWordbook?.id) {
      return null;
    }
    return currentWordbookLearningProgressReport;
  }

  /// Read-only whole-book input for goal drafts, before choosing a goal scope.
  LearningProgressReport? get currentWordbookLearningProgressReport {
    if (selectedWordbook == null || !selectedWordbookLoaded) return null;
    final now = DateTime.now();
    return _learningProgressService.buildReport(
      scopeWordIds: _wordIdsFor(_words).toSet().toList(growable: false),
      progressByWordId: _practiceStore.wordMemoryProgressByWordId,
      sessionHistory: _practiceStore.sessionHistory,
      activity: _learningActivityAt(now),
      now: now,
    );
  }

  LearningActivitySummary? _learningActivityAt(DateTime now) {
    final repository = _practiceRepository;
    return repository is DatabasePracticeRepository
        ? repository.learningActivitySummary(now, _practiceStore.sessionHistory)
        : null;
  }

  /// 当前词本范围的当日学习队列（只读派生）。
  ///
  /// - [dailyReviewLimit]：每日到期复习上限；<= 0 表示不设限。
  /// - [newWordQuota]：每日新词配额；<= 0 表示不引入新词。
  LearningSchedule learningDailySchedule({
    int dailyReviewLimit = 0,
    int newWordQuota = 0,
  }) {
    return _learningScheduler.buildDailySchedule(
      scope: _words,
      progressByWordId: _practiceStore.wordMemoryProgressByWordId,
      dailyReviewLimit: dailyReviewLimit,
      newWordQuota: newWordQuota,
    );
  }

  /// Current whole book only. Caller keeps this immutable result for launch.
  Future<LearningTodayPlan?> learningTodayPlanAsync({DateTime? now}) =>
      _prepareTodayPlan(now: now);

  /// Synchronous reference; widget consumers should use the async API.
  LearningTodayPlan? learningTodayPlan({DateTime? now}) {
    final book = selectedWordbook;
    if (book == null ||
        !selectedWordbookLoaded ||
        busy ||
        wordbookImportActive ||
        _practiceSubmissionBarrier != null) {
      return null;
    }
    final time = now ?? DateTime.now();
    final repository = _practiceRepository;
    final counts = repository is DatabasePracticeRepository
        ? LearningPerformanceTrace.sync(
            'today.counts',
            () => repository.learningTodayAnswerCounts(book.id, time),
          )
        : <int, int>{};
    // Old synchronous answer APIs may still have pending events in memory.
    for (final event in _pendingPracticeMemoryEvents) {
      final day = event.createdAt.toLocal();
      if (day.year == time.year &&
          day.month == time.month &&
          day.day == time.day) {
        counts.update(event.wordId, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return LearningPerformanceTrace.sync(
      'today.plan',
      () => buildLearningTodayPlan(
        wordbookId: book.id,
        scope: _words,
        progress: _practiceStore.wordMemoryProgressByWordId,
        todayAnswerCounts: counts,
        now: time,
        revision: practiceRevisionListenable.value,
        scopeRevision: _wordsVersion,
        goal: learningGoal,
      ),
    );
  }

  // [风险] LearningGoal 持久化（PLAN_468）：经 settings KV 通道，
  // 零 schema 迁移。写入路径独立于判题/SM-2/练习写入；通知复用
  // _practiceStore revision 单一通道，不新增订阅。
  LearningGoal? _learningGoal;
  bool _learningGoalLoaded = false;

  /// 当前学习目标；未设置或数据损坏时为 null。
  LearningGoal? get learningGoal {
    if (!_learningGoalLoaded) {
      _learningGoalLoaded = true;
      _learningGoal = _settings.loadLearningGoal();
    }
    return _learningGoal;
  }

  /// 保存学习目标并通知派生层刷新。
  void saveLearningGoal(LearningGoal goal) {
    _settings.saveLearningGoal(goal);
    _learningGoalLoaded = true;
    _learningGoal = goal;
    _practiceStore.notifyChanged();
  }

  /// 清除学习目标。
  void clearLearningGoal() {
    _settings.clearLearningGoal();
    _learningGoalLoaded = true;
    _learningGoal = null;
    _practiceStore.notifyChanged();
  }

  List<AmbientSource> get ambientSources => _ambient.sources;
  bool get ambientEnabled => _ambient.isEnabled;
  double get ambientMasterVolume => _ambient.masterVolume;
  List<AmbientPreset> get ambientPresets =>
      List<AmbientPreset>.unmodifiable(_ambientPresets);

  WordbookSearchSnapshot? get _currentWordbookSearchSnapshot {
    final selectedWordbook = _selectedWordbook;
    if (selectedWordbook == null ||
        _searchQuery.trim().isEmpty ||
        !_shouldUseLiteWordQueries(selectedWordbook)) {
      return null;
    }
    final snapshot = _wordbookSearchStore.snapshot;
    final signature = wordbookSearchSignature(
      wordbookId: selectedWordbook.id,
      query: _searchQuery,
      mode: _searchMode.name,
    );
    return snapshot.signature == signature ? snapshot : null;
  }

  List<WordEntry> get visibleWords {
    if (_lexiconUpdateActive) return const [];
    if (_visibleWordsCache != null &&
        _visibleWordsCacheVersion == _wordsVersion &&
        _visibleWordsCacheQuery == _searchQuery &&
        _visibleWordsCacheMode == _searchMode) {
      return _visibleWordsCache!;
    }

    final normalizedQuery = _searchQuery.trim();
    final selectedWordbook = _selectedWordbook;
    final computed = selectedWordbook == null || normalizedQuery.isEmpty
        ? _words
        : _shouldUseLiteWordQueries(selectedWordbook)
        ? (_currentWordbookSearchSnapshot?.entries ?? const <WordEntry>[])
        : _searchWordbookEntries(
            selectedWordbook,
            query: normalizedQuery,
            mode: _searchMode.name,
            limit: -1,
          );
    _visibleWordsCache = computed;
    _visibleWordsCacheVersion = _wordsVersion;
    _visibleWordsCacheQuery = _searchQuery;
    _visibleWordsCacheMode = _searchMode;
    return computed;
  }

  bool requiresWordbookLoadConfirmation(Wordbook wordbook) {
    if (_wordbookRepository.isLazyBuiltInPath(wordbook.path)) {
      return true;
    }
    return _shouldUseLiteWordQueries(wordbook) &&
        _loadedWordbookId != wordbook.id;
  }

  List<WordEntry> get recentWeakWordEntries {
    _ensurePracticeDerivedEntriesCache();
    return _practiceWeakEntriesCache!;
  }

  List<WordEntry> get recentRememberedWordEntries {
    _ensurePracticeDerivedEntriesCache();
    return _practiceRememberedEntriesCache!;
  }

  WordMemoryProgress? memoryProgressForWordEntry(WordEntry entry) {
    return memoryProgressForWordId(entry.id);
  }

  /// Scalar progress lookup for indexed queues; no content row is needed.
  WordMemoryProgress? memoryProgressForWordId(int? wordId) {
    if (wordId == null || wordId <= 0) {
      return null;
    }
    return _practiceStore.wordMemoryProgressByWordId[wordId];
  }

  List<String> practiceWeakReasonsForWord(WordEntry entry) {
    final key = _practiceTrackingKeyForEntry(entry);
    final reasons = _practiceStore.weakWordReasons[key];
    if (reasons == null || reasons.isEmpty) {
      return const <String>[];
    }
    return List<String>.unmodifiable(reasons);
  }

  /// Bounded word-specific evidence. Never substitutes global label counts.
  Map<String, int> practiceWeakReasonHistoryCounts(WordEntry entry) {
    final repository = _practiceRepository;
    if (entry.id == null || repository is! DatabasePracticeRepository) {
      return {};
    }
    final counts = <String, int>{};
    for (final row in repository.recentMemoryEvents(entry.id!)) {
      if (row['event_kind'] != 'weak' || row['weak_reasons_json'] == null) {
        continue;
      }
      try {
        final reasons = jsonDecode(row['weak_reasons_json'] as String);
        if (reasons is! List) continue;
        for (final reason in reasons.toSet().where(
          practiceWeakReasonIds.contains,
        )) {
          counts.update(reason as String, (n) => n + 1, ifAbsent: () => 1);
        }
      } on FormatException {
        // Corrupt historical evidence is ignored, never converted into advice.
      }
    }
    return Map.unmodifiable(counts);
  }

  void updatePracticeSessionPreferences({
    bool? autoAddWeakWordsToTask,
    bool? autoPlayPronunciation,
    bool? showHintsByDefault,
    bool? showAnswerFeedbackDialog,
    PracticeQuestionType? defaultQuestionType,
  }) => _updatePracticeSessionPreferencesImpl(
    autoAddWeakWordsToTask: autoAddWeakWordsToTask,
    autoPlayPronunciation: autoPlayPronunciation,
    showHintsByDefault: showHintsByDefault,
    showAnswerFeedbackDialog: showAnswerFeedbackDialog,
    defaultQuestionType: defaultQuestionType,
  );

  bool dismissPracticeWeakWord(WordEntry entry) =>
      _dismissPracticeWeakWordImpl(entry);

  int dismissPracticeWeakWords(Iterable<WordEntry> entries) =>
      _dismissPracticeWeakWordsImpl(entries);

  Future<int> addPracticeWordsToTask(Iterable<WordEntry> entries) =>
      _addPracticeWordsToTaskImpl(entries);

  Future<int> addPracticeWordsToFavorites(Iterable<WordEntry> entries) =>
      _addPracticeWordsToFavoritesImpl(entries);

  int clearPracticeWeakWords({bool masteredOnly = false}) =>
      _clearPracticeWeakWordsImpl(masteredOnly: masteredOnly);

  int get visibleWordCount {
    if (_lexiconUpdateActive) return 0;
    final selectedWordbook = _selectedWordbook;
    if (selectedWordbook == null) {
      return 0;
    }
    final cacheSignature = _visibleWordCountSignature(selectedWordbook);
    if (_visibleWordCountCacheSignature == cacheSignature &&
        _visibleWordCountCacheValue != null) {
      return _visibleWordCountCacheValue!;
    }
    final count = _computeVisibleWordCount(selectedWordbook);
    _visibleWordCountCacheSignature = cacheSignature;
    _visibleWordCountCacheValue = count;
    return count;
  }

  String _visibleWordCountSignature(Wordbook wordbook) {
    return '${wordbook.id}|${wordbook.wordCount}|$_loadedWordbookId|'
        '$_wordsVersion|${_searchMode.name}|$_searchQuery';
  }

  int _computeVisibleWordCount(Wordbook selectedWordbook) {
    if (_searchQuery.trim().isEmpty) {
      return selectedWordbookLoaded
          ? _words.length
          : selectedWordbook.wordCount;
    }
    if (_shouldUseLiteWordQueries(selectedWordbook)) {
      return _currentWordbookSearchSnapshot?.totalCount ?? 0;
    }
    return _wordbookRepository.countSearchWords(
      selectedWordbook.id,
      query: _searchQuery,
      mode: _searchMode.name,
    );
  }

  /// Page reads are bounded; whole-book consumers use explicit load/snapshot APIs.
  List<WordEntry> getVisibleWordsPage({required int limit, int offset = 0}) {
    if (_lexiconUpdateActive) return const [];
    if (limit <= 0) return const <WordEntry>[];
    RangeError.checkValueInInterval(
      limit,
      1,
      _maxVisibleWordsPageSize,
      'limit',
    );
    offset = math.max(0, offset);
    final selectedWordbook = _selectedWordbook;
    if (selectedWordbook == null) {
      return const <WordEntry>[];
    }
    if (_searchQuery.trim().isEmpty) {
      if (!selectedWordbookLoaded) {
        return _getDeferredWordbookPage(
          selectedWordbook,
          limit: limit,
          offset: offset,
        );
      }
      final start = offset.clamp(0, _words.length).toInt();
      final end = (start + limit).clamp(start, _words.length).toInt();
      return _words.sublist(start, end);
    }
    if (_shouldUseLiteWordQueries(selectedWordbook)) {
      final entries = _currentWordbookSearchSnapshot?.entries;
      if (entries == null || entries.isEmpty) {
        return const <WordEntry>[];
      }
      final start = offset.clamp(0, entries.length).toInt();
      final end = (start + limit).clamp(start, entries.length).toInt();
      return entries.sublist(start, end);
    }
    if (!selectedWordbookLoaded) {
      return _getDeferredWordbookPage(
        selectedWordbook,
        limit: limit,
        offset: offset,
      );
    }
    return _searchWordbookEntries(
      selectedWordbook,
      query: _searchQuery,
      mode: _searchMode.name,
      limit: limit,
      offset: offset,
    );
  }

  List<WordEntry> _getDeferredWordbookPage(
    Wordbook wordbook, {
    required int limit,
    required int offset,
  }) {
    final baseKey =
        '${wordbook.id}|$_wordsVersion|${_searchMode.name}|'
        '$_searchQuery';
    if (offset == 0) {
      final cached = _deferredWordbookPageCache[baseKey];
      if (cached != null &&
          (cached.length >= limit ||
              _deferredWordbookPageCompleteKeys.contains(baseKey))) {
        _touchDeferredWordbookPage(baseKey, cached);
        return cached.sublist(0, limit.clamp(0, cached.length));
      }
      final existing = cached ?? const <WordEntry>[];
      final requestedAdditional = limit - existing.length;
      final additional = requestedAdditional <= 0
          ? const <WordEntry>[]
          : _queryDeferredWordbookEntries(
              wordbook,
              limit: requestedAdditional,
              offset: existing.length,
            );
      final reachedEnd = additional.length < requestedAdditional;
      final merged = <WordEntry>[...existing, ...additional];
      final bounded = merged.length > _maxDeferredWordbookPageCacheWords
          ? merged.sublist(0, _maxDeferredWordbookPageCacheWords)
          : merged;
      _touchDeferredWordbookPage(baseKey, bounded);
      if (reachedEnd) {
        _deferredWordbookPageCompleteKeys.add(baseKey);
      } else {
        _deferredWordbookPageCompleteKeys.remove(baseKey);
      }
      return merged.length <= limit ? merged : merged.sublist(0, limit);
    }

    final pageKey = '$baseKey|offset:$offset|limit:$limit';
    final cached = _deferredWordbookPageCache[pageKey];
    if (cached != null) {
      _touchDeferredWordbookPage(pageKey, cached);
      return cached;
    }
    final page = _queryDeferredWordbookEntries(
      wordbook,
      limit: limit,
      offset: offset,
    );
    if (page.length <= _maxDeferredWordbookPageCacheWords) {
      _touchDeferredWordbookPage(pageKey, page);
    }
    return page;
  }

  List<WordEntry> _queryDeferredWordbookEntries(
    Wordbook wordbook, {
    required int limit,
    required int offset,
  }) {
    if (_searchQuery.trim().isNotEmpty) {
      return _searchWordbookEntries(
        wordbook,
        query: _searchQuery,
        mode: _searchMode.name,
        limit: limit,
        offset: offset,
      );
    }
    if (_shouldUseLiteWordQueries(wordbook) &&
        limit <= _maxVisibleWordsPageSize) {
      final cursor = _deferredWordbookCursors.find(wordbook.id, offset, limit);
      final anchor = offset > 0
          ? _deferredWordbookCursors.findAnchor(wordbook.id, offset, limit)
          : null;
      final anchoredPage = cursor == null && anchor != null
          ? _wordbookRepository.getWordsLiteAroundId(
              wordbook.id,
              wordId: anchor.wordId,
              beforeCount: anchor.beforeCount,
              limit: limit,
            )
          : null;
      final page = cursor != null
          ? _wordbookRepository.getWordsLiteAtCursor(cursor, limit: limit)
          : anchoredPage ??
                _queryWordbookEntries(wordbook, limit: limit, offset: offset);
      _deferredWordbookCursors.record(
        offset,
        page,
        scopeWordbookId: wordbook.id,
      );
      return page;
    }
    return _queryWordbookEntries(wordbook, limit: limit, offset: offset);
  }

  void _touchDeferredWordbookPage(String key, List<WordEntry> page) {
    _deferredWordbookPageCache.remove(key);
    _deferredWordbookPageCache[key] = page;
    while (_deferredWordbookPageCache.length >
        AppState._maxDeferredWordbookPageCacheEntries) {
      final oldestKey = _deferredWordbookPageCache.keys.first;
      _deferredWordbookPageCache.remove(oldestKey);
      _deferredWordbookPageCompleteKeys.remove(oldestKey);
    }
  }

  List<WordEntry> _queryWordbookEntries(
    Wordbook wordbook, {
    required int limit,
    int offset = 0,
    bool? includeFields,
  }) {
    final resolvedIncludeFields =
        includeFields ?? !_shouldUseLiteWordQueries(wordbook);
    if (resolvedIncludeFields) {
      return _wordbookRepository.getWords(
        wordbook.id,
        limit: limit,
        offset: offset,
      );
    }
    return _wordbookRepository.getWordsLite(
      wordbook.id,
      limit: limit,
      offset: offset,
    );
  }

  Future<List<WordEntry>> _queryWordbookEntriesAsync(
    Wordbook wordbook, {
    int? limit,
    int offset = 0,
    bool? includeFields,
  }) {
    final resolvedIncludeFields =
        includeFields ?? !_shouldUseLiteWordQueries(wordbook);
    if (resolvedIncludeFields) {
      return Future<List<WordEntry>>.sync(
        () => _wordbookRepository.getWords(
          wordbook.id,
          limit: limit ?? -1,
          offset: offset,
        ),
      );
    }
    return LearningPerformanceTrace.async(
      'wordbook.worker_load',
      () => _wordbookRepository.getWordsLiteAsync(
        wordbook.id,
        limit: limit ?? -1,
        offset: offset,
      ),
    );
  }

  List<WordEntry> _searchWordbookEntries(
    Wordbook wordbook, {
    required String query,
    required String mode,
    required int limit,
    int offset = 0,
  }) {
    if (_shouldUseLiteWordQueries(wordbook)) {
      return _wordbookRepository.searchWordsLite(
        wordbook.id,
        query: query,
        mode: mode,
        limit: limit,
        offset: offset,
      );
    }
    return _wordbookRepository.searchWords(
      wordbook.id,
      query: query,
      mode: mode,
      limit: limit,
      offset: offset,
    );
  }

  int? findVisibleWordOffsetByPrefix(String prefix) {
    final selectedWordbook = _selectedWordbook;
    if (selectedWordbook == null) {
      return null;
    }
    return _wordbookRepository.findSearchOffsetByPrefix(
      selectedWordbook.id,
      prefix: prefix,
      query: _searchQuery,
      mode: _searchMode.name,
    );
  }

  int? findVisibleWordOffsetByInitial(String initial) {
    final selectedWordbook = _selectedWordbook;
    if (selectedWordbook == null) {
      return null;
    }
    return _wordbookRepository.findSearchOffsetByInitial(
      selectedWordbook.id,
      initial: initial,
      query: _searchQuery,
      mode: _searchMode.name,
    );
  }

  int? findVisibleWordOffsetForEntry(WordEntry entry) {
    final selectedWordbook = _selectedWordbook;
    if (selectedWordbook == null || entry.wordbookId != selectedWordbook.id) {
      return null;
    }
    final wordId = entry.id;
    if ((_searchQuery.trim().isEmpty && selectedWordbookLoaded) ||
        wordId == null ||
        wordId <= 0) {
      final index = _indexOfWordEntry(visibleWords, entry);
      return index < 0 ? null : index;
    }
    final entries = visibleWords;
    if (entries is IndexedWordEntries) {
      final index = entries.indexForId(wordId);
      return index < 0 ? null : index;
    }
    final offset = _wordbookRepository.findSearchOffsetByWordId(
      selectedWordbook.id,
      wordId: wordId,
      query: _searchQuery,
      mode: _searchMode.name,
    );
    if (offset != null) {
      if (!selectedWordbookLoaded && _searchQuery.trim().isEmpty) {
        _deferredWordbookCursors.recordAnchor(
          selectedWordbook.id,
          wordId,
          offset,
        );
      }
      return offset;
    }
    final fallbackIndex = visibleWords.indexWhere(
      (item) => _isSameWordEntry(item, entry),
    );
    return fallbackIndex < 0 ? null : fallbackIndex;
  }

  WordEntry? get currentWord {
    // [性能] 签名命中则直接返回缓存，避免每次 notifyListeners 被各页面 token 重复 O(n) 计算。
    if (_wordbookRepository is! RevisionedWordDetails &&
        _currentWordCacheValid &&
        _currentWordCacheWordsVersion == _wordsVersion &&
        _currentWordCacheIndex == _currentWordIndex &&
        identical(_currentWordCacheTransient, _transientCurrentWord) &&
        _currentWordCacheQuery == _searchQuery &&
        _currentWordCacheMode == _searchMode &&
        _currentWordCacheWordbookId == _selectedWordbook?.id) {
      return _currentWordCacheValue;
    }
    final value = _computeCurrentWord();
    _currentWordCacheValid = true;
    _currentWordCacheValue = value;
    _currentWordCacheWordsVersion = _wordsVersion;
    _currentWordCacheIndex = _currentWordIndex;
    _currentWordCacheTransient = _transientCurrentWord;
    _currentWordCacheQuery = _searchQuery;
    _currentWordCacheMode = _searchMode;
    _currentWordCacheWordbookId = _selectedWordbook?.id;
    return value;
  }

  WordEntry? _computeCurrentWord() {
    if (_lexiconUpdateActive) return null;
    WordEntry? resolveHydrated(WordEntry? entry) {
      if (entry == null) return null;
      return _hydratedWordCache[_hydrationCacheKey(entry)] ?? entry;
    }

    final transient = _transientCurrentWord;
    final searchActive = _searchQuery.trim().isNotEmpty;
    if (transient != null &&
        (_selectedWordbook == null ||
            transient.wordbookId == _selectedWordbook!.id)) {
      if (!searchActive) {
        if (_words.isEmpty || _indexOfWordEntry(_words, transient) < 0) {
          return resolveHydrated(transient);
        }
      } else if (_indexOfWordEntry(visibleWords, transient) >= 0) {
        return resolveHydrated(transient);
      }
    }
    if (_currentWordIndex < 0 || _currentWordIndex >= _words.length) {
      return resolveHydrated(_scopeWords.isEmpty ? null : _scopeWords.first);
    }
    final current = _words[_currentWordIndex];
    if (!searchActive) return resolveHydrated(current);
    if (_indexOfWordEntry(visibleWords, current) >= 0) {
      return resolveHydrated(current);
    }
    return resolveHydrated(_scopeWords.isEmpty ? null : _scopeWords.first);
  }

  String _localizedBuiltinWordbookName(String path) {
    final language = AppI18n.normalizeLanguageCode(_uiLanguage);
    if (path == 'builtin:favorites') {
      return switch (language) {
        'zh' => '收藏',
        'ja' => 'お気に入り',
        'de' => 'Favoriten',
        'fr' => 'Favoris',
        'es' => 'Favoritos',
        _ => 'Favorites',
      };
    }
    if (path == 'builtin:task') {
      return switch (language) {
        'zh' => '任务',
        'ja' => 'タスク',
        'de' => 'Aufgabe',
        'fr' => 'Tache',
        'es' => 'Tarea',
        _ => 'Task',
      };
    }
    return '';
  }

  Wordbook _withLocalizedBuiltinName(Wordbook wordbook) {
    final localized = _localizedBuiltinWordbookName(wordbook.path);
    if (localized.isEmpty || localized == wordbook.name) return wordbook;
    return Wordbook(
      id: wordbook.id,
      name: localized,
      path: wordbook.path,
      wordCount: wordbook.wordCount,
      createdAt: wordbook.createdAt,
    );
  }

  void _refreshLocalizedWordbookNames() {
    if (_wordbooks.isEmpty) return;
    _wordbooks = _wordbooks
        .map(_withLocalizedBuiltinName)
        .toList(growable: false);

    final selectedId = _selectedWordbook?.id;
    if (selectedId != null) {
      _selectedWordbook = _wordbooks
          .where((item) => item.id == selectedId)
          .cast<Wordbook?>()
          .firstOrNull;
    }

    final playingId = _playbackStore.playingWordbookId;
    if (playingId != null) {
      final playingBook = _wordbooks
          .where((item) => item.id == playingId)
          .cast<Wordbook?>()
          .firstOrNull;
      if (playingBook != null) {
        _playbackStore.playingWordbookName = playingBook.name;
      }
    }
  }

  Future<void> init() => _initImpl();

  void clearMessage() => _clearMessageImpl();

  void setUiLanguage(String language) => _setUiLanguageImpl(language);

  void setUiLanguageFollowSystem() => _setUiLanguageFollowSystemImpl();

  void completeFirstRunSetup({
    required String languageSelection,
    required String theme,
    required Set<String> enabledModuleIds,
  }) => _completeFirstRunSetupImpl(
    languageSelection: languageSelection,
    theme: theme,
    enabledModuleIds: enabledModuleIds,
  );

  void setStartupPage(AppHomeTab page) => _setStartupPageImpl(page);

  void setFocusStartupTab(FocusStartupTab tab) => _setFocusStartupTabImpl(tab);

  void setStudyStartupTab(StudyStartupTab tab) => _setStudyStartupTabImpl(tab);

  bool isModuleEnabled(String moduleId) {
    return ModuleRuntimeGuard(_moduleToggleState).canAccess(moduleId);
  }

  void setModuleEnabled(String moduleId, bool enabled) =>
      _setModuleEnabledImpl(moduleId, enabled);

  void setToolboxEntryOrder(List<String> moduleIds) =>
      _setToolboxEntryOrderImpl(moduleIds);

  void setToolboxQuickEntries(List<String> moduleIds) =>
      _setToolboxQuickEntriesImpl(moduleIds);

  void hideToolboxEntry(String moduleId) => _hideToolboxEntryImpl(moduleId);

  void restoreToolboxEntry(String moduleId) =>
      _restoreToolboxEntryImpl(moduleId);

  void resetToolboxLayout() => _resetToolboxLayoutImpl();

  void setWeatherEnabled(bool enabled) => _setWeatherEnabledImpl(enabled);

  void setStartupTodoPromptEnabled(bool enabled) =>
      _setStartupTodoPromptEnabledImpl(enabled);

  void setTodoSystemRemindersEnabled(bool enabled) =>
      _setTodoSystemRemindersEnabledImpl(enabled);

  void setToolboxAutoAdjustSystemVolumeEnabled(bool enabled) =>
      _setToolboxAutoAdjustSystemVolumeEnabledImpl(enabled);

  void setBottomNavigationAutoHideEnabled(bool enabled) =>
      _setBottomNavigationAutoHideEnabledImpl(enabled);

  void suppressStartupTodoPromptForToday() =>
      _suppressStartupTodoPromptForTodayImpl();

  Future<void> refreshStartupTodoPromptContent({bool force = false}) =>
      _refreshStartupTodoPromptContentImpl(force: force);

  Future<void> refreshWeather({bool force = false}) =>
      _refreshWeatherImpl(force: force);

  void refreshWeatherIfStale() => _refreshWeatherIfStaleImpl();

  Future<void> saveAmbientPresetFromCurrentMix(String name) =>
      AppStateAmbientDomain(this).saveAmbientPresetFromCurrentMix(name);

  Future<void> deleteAmbientPreset(String presetId) =>
      AppStateAmbientDomain(this).deleteAmbientPreset(presetId);

  Future<void> applyAmbientPreset(String presetId) =>
      AppStateAmbientDomain(this).applyAmbientPreset(presetId);

  Future<void> setAmbientMasterVolume(double value) =>
      AppStateAmbientDomain(this).setAmbientMasterVolume(value);

  Future<void> setAmbientEnabled(bool value) =>
      AppStateAmbientDomain(this).setAmbientEnabled(value);

  Future<void> setAmbientSourceEnabled(String sourceId, bool enabled) =>
      AppStateAmbientDomain(this).setAmbientSourceEnabled(sourceId, enabled);

  Future<void> setAmbientSourceVolume(String sourceId, double value) =>
      AppStateAmbientDomain(this).setAmbientSourceVolume(sourceId, value);

  Future<void> addAmbientFileSource() =>
      AppStateAmbientDomain(this).addAmbientFileSource();

  Future<List<OnlineAmbientSoundOption>> fetchOnlineAmbientCatalog({
    bool forceRefresh = false,
  }) => AppStateAmbientDomain(
    this,
  ).fetchOnlineAmbientCatalog(forceRefresh: forceRefresh);

  Future<Set<String>> fetchDownloadedOnlineAmbientRelativePaths() =>
      AppStateAmbientDomain(this).fetchDownloadedOnlineAmbientRelativePaths();

  Future<String?> downloadOnlineAmbientSource(
    OnlineAmbientSoundOption option,
  ) => AppStateAmbientDomain(this).downloadOnlineAmbientSource(option);

  Future<String?> downloadOnlineAmbientSourceWithProgress(
    OnlineAmbientSoundOption option,
    void Function(ResourceDownloadProgress progress)? onProgress,
  ) => AppStateAmbientDomain(
    this,
  ).downloadOnlineAmbientSourceWithProgress(option, onProgress);

  Future<bool> deleteDownloadedOnlineAmbientSource(
    OnlineAmbientSoundOption option,
  ) => AppStateAmbientDomain(this).deleteDownloadedOnlineAmbientSource(option);

  Future<String?> pickBackgroundImageByPicker() =>
      AppStateAmbientDomain(this).pickBackgroundImageByPicker();

  Future<void> removeAmbientSource(String sourceId) =>
      AppStateAmbientDomain(this).removeAmbientSource(sourceId);

  Future<AsrResult> transcribeRecording(
    String audioPath, {
    String? expectedText,
    AsrProviderType? provider,
    AsrProgressCallback? onProgress,
  }) => AppStateAsrDomain(this).transcribeRecording(
    audioPath,
    expectedText: expectedText,
    provider: provider,
    onProgress: onProgress,
  );

  Future<String?> startAsrRecording({AsrProviderType? provider}) =>
      AppStateAsrDomain(this).startAsrRecording(provider: provider);

  Future<String?> stopAsrRecording() =>
      AppStateAsrDomain(this).stopAsrRecording();

  Future<void> cancelAsrRecording() =>
      AppStateAsrDomain(this).cancelAsrRecording();

  void stopAsrProcessing() => AppStateAsrDomain(this).stopAsrProcessing();

  Future<String?> startVoiceInputRecording({bool forceRecorder = false}) =>
      AppStateAsrDomain(
        this,
      ).startVoiceInputRecording(forceRecorder: forceRecorder);

  Future<String?> stopVoiceInputRecording() =>
      AppStateAsrDomain(this).stopVoiceInputRecording();

  Future<void> cancelVoiceInputRecording() =>
      AppStateAsrDomain(this).cancelVoiceInputRecording();

  void stopVoiceInputProcessing() =>
      AppStateAsrDomain(this).stopVoiceInputProcessing();

  Future<AsrResult> transcribeVoiceInputRecording(
    String audioPath, {
    AsrProgressCallback? onProgress,
  }) => AppStateAsrDomain(
    this,
  ).transcribeVoiceInputRecording(audioPath, onProgress: onProgress);

  Future<AsrOfflineModelStatus> getVoiceInputOfflineModelStatus() =>
      AppStateAsrDomain(this).getVoiceInputOfflineModelStatus();

  Future<void> prepareVoiceInputOfflineModel({
    AsrProgressCallback? onProgress,
  }) => AppStateAsrDomain(
    this,
  ).prepareVoiceInputOfflineModel(onProgress: onProgress);

  Future<void> removeVoiceInputOfflineModel() =>
      AppStateAsrDomain(this).removeVoiceInputOfflineModel();

  Future<AsrOfflineModelStatus> getAsrOfflineModelStatus(
    AsrProviderType provider,
  ) => AppStateAsrDomain(this).getAsrOfflineModelStatus(provider);

  Future<void> prepareAsrOfflineModel(
    AsrProviderType provider, {
    AsrProgressCallback? onProgress,
  }) => AppStateAsrDomain(
    this,
  ).prepareAsrOfflineModel(provider, onProgress: onProgress);

  Future<void> removeAsrOfflineModel(AsrProviderType provider) =>
      AppStateAsrDomain(this).removeAsrOfflineModel(provider);

  Future<PronScoringPackStatus> getPronScoringPackStatus(
    PronScoringMethod method,
  ) => AppStateAsrDomain(this).getPronScoringPackStatus(method);

  Future<void> preparePronScoringPack(
    PronScoringMethod method, {
    AsrProgressCallback? onProgress,
  }) => AppStateAsrDomain(
    this,
  ).preparePronScoringPack(method, onProgress: onProgress);

  Future<void> removePronScoringPack(PronScoringMethod method) =>
      AppStateAsrDomain(this).removePronScoringPack(method);

  PronunciationComparison comparePronunciation(
    String expected,
    String recognized,
  ) => AppStateAsrDomain(this).comparePronunciation(expected, recognized);

  Future<List<DatabaseBackupInfo>> listDatabaseBackups() =>
      AppStateExportDomain(this).listDatabaseBackups();

  Future<DatabaseBackupRestorePreview> prepareDatabaseBackupRestore(
    DatabaseBackupInfo backup,
  ) => _database.prepareSafetyBackupRestore(backup.path);

  Future<bool> deleteDatabaseBackup(DatabaseBackupInfo backup) =>
      AppStateExportDomain(this).deleteDatabaseBackup(backup);

  Future<String> getDefaultUserDataExportDirectoryPath() =>
      AppStateExportDomain(this).getDefaultUserDataExportDirectoryPath();

  Future<String?> exportUserData({
    Iterable<UserDataExportSection>? sections,
    String? directoryPath,
    String? fileName,
  }) => AppStateExportDomain(this).exportUserData(
    sections: sections,
    directoryPath: directoryPath,
    fileName: fileName,
  );

  Future<bool> restoreUserDataExport(String filePath) =>
      AppStateExportDomain(this).restoreUserDataExport(filePath);

  PracticeReviewExportPayload buildPracticeReviewExportPayload({
    Iterable<PracticeSessionRecord>? records,
    Iterable<WordEntry>? wrongNotebookEntries,
    Map<String, Object?> metadata = const <String, Object?>{},
  }) => AppStateExportDomain(this).buildPracticeReviewExportPayload(
    records: records,
    wrongNotebookEntries: wrongNotebookEntries,
    metadata: metadata,
  );

  Future<String?> exportPracticeReviewData({
    required PracticeExportFormat format,
    String? directoryPath,
    String? fileName,
    Iterable<PracticeSessionRecord>? records,
    Iterable<WordEntry>? wrongNotebookEntries,
    Map<String, Object?> metadata = const <String, Object?>{},
  }) => AppStateExportDomain(this).exportPracticeReviewData(
    format: format,
    directoryPath: directoryPath,
    fileName: fileName,
    records: records,
    wrongNotebookEntries: wrongNotebookEntries,
    metadata: metadata,
  );

  PracticeWrongNotebookExportPayload buildPracticeWrongNotebookExportPayload({
    required Iterable<WordEntry> entries,
    Map<String, Object?> metadata = const <String, Object?>{},
  }) => AppStateExportDomain(this).buildPracticeWrongNotebookExportPayload(
    entries: entries,
    metadata: metadata,
  );

  Future<String?> exportPracticeWrongNotebookData({
    required Iterable<WordEntry> entries,
    required PracticeExportFormat format,
    String? directoryPath,
    String? fileName,
    Map<String, Object?> metadata = const <String, Object?>{},
  }) => AppStateExportDomain(this).exportPracticeWrongNotebookData(
    entries: entries,
    format: format,
    directoryPath: directoryPath,
    fileName: fileName,
    metadata: metadata,
  );

  Future<bool> restoreDatabaseBackup(
    DatabaseBackupInfo backup, {
    DatabaseBackupRestorePreview? preview,
  }) => AppStateExportDomain(
    this,
  ).restoreDatabaseBackup(backup, preview: preview);

  Future<void> ensureRemoteResourcePrewarmOnDemand() =>
      _ensureRemoteResourcePrewarmOnDemandImpl();

  Future<void> loadSleepAssistantData() => _loadSleepAssistantDataImpl();

  void saveSleepProfile(SleepProfile profile) => _saveSleepProfileImpl(profile);

  void updateSleepAssessmentDraft(SleepAssessmentDraftState draft) =>
      _updateSleepAssessmentDraftImpl(draft);

  void saveSleepDailyLog(SleepDailyLog log) => _saveSleepDailyLogImpl(log);

  void saveSleepNightEvent(SleepNightEvent event) =>
      _saveSleepNightEventImpl(event);

  void saveSleepThoughtEntry(SleepThoughtEntry entry) =>
      _saveSleepThoughtEntryImpl(entry);

  SleepDailyLog? sleepDailyLogByDateKey(String dateKey) =>
      _sleepDailyLogByDateKeyImpl(dateKey);

  void setSleepActiveRoutineTemplate(String templateId) =>
      _setSleepActiveRoutineTemplateImpl(templateId);

  void replaceSleepRoutineTemplates(List<SleepRoutineTemplate> templates) =>
      _replaceSleepRoutineTemplatesImpl(templates);

  void saveSleepRoutineTemplate(SleepRoutineTemplate template) =>
      _saveSleepRoutineTemplateImpl(template);

  void deleteSleepRoutineTemplate(String templateId) =>
      _deleteSleepRoutineTemplateImpl(templateId);

  void startSleepRoutine([String? templateId]) =>
      _startSleepRoutineImpl(templateId);

  void pauseSleepRoutine() => _pauseSleepRoutineImpl();

  void resumeSleepRoutine() => _resumeSleepRoutineImpl();

  void advanceSleepRoutine() => _advanceSleepRoutineImpl();

  void tickSleepRoutine() => _tickSleepRoutineImpl();

  void stopSleepRoutine() => _stopSleepRoutineImpl();

  void setSleepCurrentPlan(SleepPlan? plan) => _setSleepCurrentPlanImpl(plan);

  void updateSleepDashboardState(SleepDashboardState state) =>
      _updateSleepDashboardStateImpl(state);

  void startSleepProgram(SleepProgramType type) => _startSleepProgramImpl(type);

  void completeSleepProgramDay(int day) => _completeSleepProgramDayImpl(day);

  void startSleepNightRescue(SleepNightRescueMode mode) =>
      _startSleepNightRescueImpl(mode);

  void finishSleepNightRescue({
    String? suggestedAction,
    bool hasLeftBed = false,
  }) => _finishSleepNightRescueImpl(
    suggestedAction: suggestedAction,
    hasLeftBed: hasLeftBed,
  );

  @override
  void didChangeLocales(List<Locale>? locales) {
    super.didChangeLocales(locales);
    _didChangeLocalesImpl(locales);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      _sleepRoutineController.synchronize();
      _sleepSoundController.synchronize();
    }
    _didChangeAppLifecycleStateImpl(state);
  }

  int? consumePendingTodoReminderLaunchId() =>
      _consumePendingTodoReminderLaunchIdImpl();

  void setTestModeEnabled(bool enabled) => _setTestModeEnabledImpl(enabled);

  void toggleTestModeReveal() => _toggleTestModeRevealImpl();

  void toggleTestModeHint() => _toggleTestModeHintImpl();

  void resetTestModeProgress() => _resetTestModeProgressImpl();

  void recordPracticeSession({
    required String title,
    required int total,
    required int remembered,
    required List<String> rememberedWords,
    required List<String> weakWords,
    List<WordEntry>? rememberedEntries,
    List<WordEntry>? weakEntries,
    Map<String, List<String>> weakReasonIdsByWord =
        const <String, List<String>>{},
  }) => _recordPracticeSessionImpl(
    title: title,
    total: total,
    remembered: remembered,
    rememberedWords: rememberedWords,
    weakWords: weakWords,
    rememberedEntries: rememberedEntries,
    weakEntries: weakEntries,
    weakReasonIdsByWord: weakReasonIdsByWord,
  );

  void startPracticeSession({required String title}) =>
      _startPracticeSessionImpl(title: title);

  Future<void> commitPracticeSessionAnswer({
    required PracticeSessionSubmission submission,
    required String title,
    required List<WordEntry> words,
    PracticeRecoveryContext? recoveryContext,
  }) async {
    await _commitDurablePracticeAnswer(
      submission,
      title,
      words,
      recoveryContext,
    );
  }

  Future<void> preparePracticeRecovery(
    PracticeRecoveryContext context,
    Map<String, Object?> view,
  ) => _withRecoveryWriter(
    (writer) => _registerRecoveryContext(writer, context, view),
  );
  Future<void> updatePracticeRecoveryView(
    String id,
    int cursor,
    Map<String, Object?> view,
  ) => _withRecoveryWriter(
    (writer) => writer.updateRecoveryView(id, cursor, view),
  );
  Future<void> setPracticeRecoveryStatus(String id, String status) =>
      _withRecoveryWriter((writer) => writer.setRecoveryStatus(id, status));
  Future<List<Map<String, Object?>>> listPracticeRecovery({
    int limit = 50,
    int offset = 0,
  }) => _withRecoveryWriter(
    (writer) => writer.listRecovery(limit: limit, offset: offset),
  );
  Future<PracticeRecoveredSession> readPracticeRecovery(String id) =>
      _withRecoveryWriter((writer) => writer.readRecovery(id));

  Future<PracticePinnedRecoveryCheckpoint> readPinnedPracticeRecovery(
    String id,
  ) => _withRecoveryWriter((writer) => writer.readPinnedRecovery(id));

  Future<List<PracticeRecoveredAnswer>> readPinnedPracticeAnswers(
    PracticePinnedRecoveryCheckpoint checkpoint, {
    int offset = 0,
    int limit = 60,
  }) => _withRecoveryWriter(
    (writer) => writer.readPinnedRecoveryAnswers(
      checkpoint,
      offset: offset,
      limit: limit,
    ),
  );

  Future<void> waitForPracticeSubmission() async {
    while (_practiceSubmissionBarrier != null) {
      await _practiceSubmissionBarrier!.future;
    }
  }

  Future<void> closePracticePersistence() =>
      _withPracticeSubmissionBarrier(() async {
        final writer = _practiceWriter;
        await writer?.close();
        _practiceWriter = null;
        _registeredPracticeSessions.clear();
        _registeredRecoveryContext = null;
      });

  void recordPracticeAnswer({
    required WordEntry entry,
    required bool remembered,
    List<String> weakReasonIds = const <String>[],
    bool addToWrongNotebook = true,
    String? sessionTitle,
  }) => _recordPracticeAnswerImpl(
    entry: entry,
    remembered: remembered,
    weakReasonIds: weakReasonIds,
    addToWrongNotebook: addToWrongNotebook,
    sessionTitle: sessionTitle,
  );

  void finishPracticeSession({
    required String title,
    required int total,
    required int remembered,
    Map<String, List<String>> weakReasonIdsByWord =
        const <String, List<String>>{},
  }) => _finishPracticeSessionImpl(
    title: title,
    total: total,
    remembered: remembered,
    weakReasonIdsByWord: weakReasonIdsByWord,
  );

  void updatePracticeRoundSettings({
    PracticeRoundSource? source,
    PracticeRoundStartMode? startMode,
    int? roundSize,
    bool? shuffle,
    bool? collapsed,
  }) => _updatePracticeRoundSettingsImpl(
    source: source,
    startMode: startMode,
    roundSize: roundSize,
    shuffle: shuffle,
    collapsed: collapsed,
  );

  List<WordEntry> beginPracticeBatch({
    required String cursorKey,
    required List<WordEntry> sourceWords,
    required int batchSize,
    WordEntry? anchorWord,
    int? cursorAdvance,
  }) => _beginPracticeBatchImpl(
    cursorKey: cursorKey,
    sourceWords: sourceWords,
    batchSize: batchSize,
    anchorWord: anchorWord,
    cursorAdvance: cursorAdvance,
  );

  int previewPracticeBatchStartIndex({
    required String cursorKey,
    required List<WordEntry> sourceWords,
    PracticeRoundStartMode? startMode,
    WordEntry? anchorWord,
  }) => _previewPracticeBatchStartIndexImpl(
    cursorKey: cursorKey,
    sourceWords: sourceWords,
    startMode: startMode,
    anchorWord: anchorWord,
  );

  Future<void> setSearchQuery(String value) =>
      _setSearchCriteriaImpl(query: value, mode: _searchMode);

  Future<void> setSearchMode(SearchMode mode) =>
      _setSearchCriteriaImpl(query: _searchQuery, mode: mode);

  Future<void> setSearchCriteria({
    required String query,
    required SearchMode mode,
  }) => _setSearchCriteriaImpl(query: query, mode: mode);

  Future<void> selectWordbook(
    Wordbook? wordbook, {
    String? focusWord,
    int? focusWordId,
  }) => _selectWordbookImpl(
    wordbook,
    focusWord: focusWord,
    focusWordId: focusWordId,
  );

  void selectWordIndex(int index) => _selectWordIndexImpl(index);

  void selectWordByText(String word) => _selectWordByTextImpl(word);

  Future<void> selectWordEntry(WordEntry entry) => _selectWordEntryImpl(entry);

  /// Read details without moving the study/playback cursor. Missing or removed
  /// entries retain the practice snapshot rather than resolving another word.
  FutureOr<WordEntry> wordDetailsForEntry(WordEntry entry) {
    try {
      return _hydrateWordEntryIfNeeded(entry);
    } catch (error, stack) {
      return Future<WordEntry>.error(error, stack);
    }
  }

  Future<void> createWordbook(String name) async {
    if (name.trim().isEmpty) return;
    _setBusy(true);
    try {
      final id = _wordbookRepository.createWordbook(name.trim());
      await _reloadWordbooks(
        keepCurrentSelection: false,
        preloadSelectedWords: false,
      );
      final created = _wordbooks
          .where((item) => item.id == id)
          .cast<Wordbook?>()
          .firstOrNull;
      if (created != null) {
        await selectWordbook(created);
      }
    } catch (error) {
      _setMessage(
        'errorCreateWordbookFailed',
        params: <String, Object?>{'error': error},
      );
    } finally {
      _setBusy(false);
    }
  }

  Future<void> refreshBuiltInWordbookCatalog() async {
    _setBusy(true, messageKey: 'busyLoadingWordbook');
    try {
      await _wordbookRepository.syncBuiltInWordbooksCatalog();
      await _reloadWordbooks(keepCurrentSelection: true);
      await _syncSpecialWordbooks();
    } catch (error) {
      _setMessage(
        'errorImportFailed',
        params: <String, Object?>{'error': error},
      );
    } finally {
      _setBusy(false);
    }
  }

  Future<void> renameWordbook(Wordbook wordbook, String newName) async {
    _setBusy(true);
    try {
      _wordbookRepository.renameWordbook(wordbook.id, newName.trim());
      await _reloadWordbooks(keepCurrentSelection: true);
    } catch (error) {
      _setMessage(
        'errorRenameWordbookFailed',
        params: <String, Object?>{'error': error},
      );
    } finally {
      _setBusy(false);
    }
  }

  Future<void> deleteWordbook(Wordbook wordbook) async {
    _setBusy(true);
    try {
      _wordbookRepository.deleteManagedWordbook(wordbook.id);
      await _reloadWordbooks(keepCurrentSelection: true);
      await _syncSpecialWordbooks();
    } catch (error) {
      _setMessage(
        'errorDeleteWordbookFailed',
        params: <String, Object?>{'error': error},
      );
    } finally {
      _setBusy(false);
    }
  }

  Future<void> importWordbookByPicker({
    Future<String?> Function(String suggestedName)? requestName,
  }) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const <String>['json', 'jsonl', 'csv', 'mdx', 'gz'],
    );
    if (result == null || result.files.isEmpty) {
      return;
    }
    final filePath = result.files.single.path?.trim() ?? '';
    if (filePath.isEmpty) {
      return;
    }

    final suggestedName = _deriveImportedWordbookNameFromPath(filePath);
    final requested = await requestName?.call(suggestedName);
    final resolvedName = (requested ?? suggestedName).trim();
    if (resolvedName.isEmpty) {
      return;
    }
    await importWordbookFile(filePath, resolvedName);
  }

  Future<void> importWordbookFile(String filePath, String name) async {
    final normalizedPath = filePath.trim();
    final normalizedName = name.trim().isEmpty
        ? _deriveImportedWordbookNameFromPath(filePath)
        : name.trim();
    if (normalizedPath.isEmpty || normalizedName.isEmpty) {
      return;
    }

    _wordbookImportStore.start(normalizedName);
    _setBusy(
      true,
      messageKey: 'busyImportingWordbook',
      detail: normalizedName,
      progress: null,
    );
    try {
      final imported = await _wordbookRepository.importWordbookFileAsync(
        filePath: normalizedPath,
        name: normalizedName,
        onProgress: (processedEntries, totalEntries) {
          _wordbookImportStore.update(
            processedEntries: processedEntries,
            totalEntries: totalEntries,
          );
        },
      );
      await _reloadWordbooks(
        keepCurrentSelection: false,
        preloadSelectedWords: false,
      );
      final importedWordbook = _wordbooks
          .where((item) => item.path == normalizedPath)
          .cast<Wordbook?>()
          .firstOrNull;
      if (importedWordbook != null) {
        await selectWordbook(importedWordbook);
      }
      await _syncSpecialWordbooks();
      _setMessage(
        'importWordbookSuccess',
        params: <String, Object?>{'count': imported},
      );
    } catch (error) {
      _setMessage(
        'errorImportFailed',
        params: <String, Object?>{'error': error},
      );
    } finally {
      _wordbookImportStore.finish();
      _setBusy(false);
    }
  }

  Future<void> importLegacyDatabaseByPicker() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const <String>['db'],
    );
    if (result == null || result.files.isEmpty) {
      return;
    }
    final filePath = result.files.single.path?.trim() ?? '';
    if (filePath.isEmpty) {
      return;
    }

    _setBusy(true, messageKey: 'busyMigratingLegacyData');
    try {
      final imported = await _wordbookRepository.importLegacyDatabase(filePath);
      await _reloadWordbooks(keepCurrentSelection: false);
      await _syncSpecialWordbooks();
      _setMessage(
        'migrationSuccess',
        params: <String, Object?>{'count': imported},
      );
    } catch (error) {
      _setMessage(
        'errorImportFailed',
        params: <String, Object?>{'error': error},
      );
    } finally {
      _setBusy(false);
    }
  }

  String _deriveImportedWordbookNameFromPath(String filePath) {
    final basename = p.basename(filePath.trim());
    final lower = basename.toLowerCase();
    if (lower.endsWith('.json.gz')) {
      return basename.substring(0, basename.length - '.json.gz'.length);
    }
    if (lower.endsWith('.jsonl')) {
      return basename.substring(0, basename.length - '.jsonl'.length);
    }
    return p.basenameWithoutExtension(basename);
  }

  Future<bool> saveWord({
    WordEntry? original,
    required String word,
    required List<WordFieldItem> fields,
    String rawContent = '',
  }) async {
    final selected = _selectedWordbook;
    if (selected == null) return false;
    if (word.trim().isEmpty) {
      _setMessage('errorWordEmpty');
      _notifyStateChanged();
      return false;
    }

    String? derivePrimaryGloss(List<WordFieldItem> fields, String rawContent) {
      for (final field in fields) {
        if (field.key != 'meaning') {
          continue;
        }
        final text = field.asText().trim();
        if (text.isNotEmpty) {
          return text;
        }
      }
      final normalizedRaw = rawContent.trim();
      return normalizedRaw.isEmpty ? null : normalizedRaw;
    }

    final payload = WordEntryPayload(
      word: word.trim(),
      fields: fields,
      rawContent: rawContent,
      entryUid: original?.entryUid,
      primaryGloss:
          derivePrimaryGloss(fields, rawContent) ?? original?.primaryGloss,
      schemaVersion: original?.schemaVersion,
      sortIndex: original?.sortIndex,
      sourcePayloadJson: original?.sourcePayloadJson,
    );

    _setBusy(true);
    try {
      if (original == null) {
        _wordbookRepository.addWord(selected.id, payload);
      } else {
        _wordbookRepository.updateWord(
          wordbookId: selected.id,
          sourceWord: original.word,
          sourceWordId: original.id,
          sourceEntryUid: original.entryUid,
          sourcePrimaryGloss:
              original.primaryGloss ?? original.summaryMeaningText,
          payload: payload,
        );
      }
      await _reloadWordbooks(
        keepCurrentSelection: true,
        preloadSelectedWords: false,
      );
      await selectWordbook(_selectedWordbook, focusWord: word.trim());
      await _syncSpecialWordbooks();
      return true;
    } catch (error) {
      _setMessage(
        'errorSaveWordFailed',
        params: <String, Object?>{'error': error},
      );
      return false;
    } finally {
      _setBusy(false);
    }
  }

  Future<int> importWordsBatch(List<WordEntryPayload> payloads) async {
    final selected = _selectedWordbook;
    if (selected == null || payloads.isEmpty) return 0;
    _setBusy(true);
    var imported = 0;
    try {
      for (final payload in payloads) {
        final word = payload.word.trim();
        if (word.isEmpty) continue;
        _wordbookRepository.upsertWord(
          selected.id,
          payload.copyWith(word: word, fields: mergeFieldItems(payload.fields)),
        );
        imported += 1;
      }
      await _reloadWordbooks(
        keepCurrentSelection: true,
        preloadSelectedWords: false,
      );
      await selectWordbook(_selectedWordbook);
      await _syncSpecialWordbooks();
      _setMessage(
        'importWordbookSuccess',
        params: <String, Object?>{'count': imported},
      );
      return imported;
    } catch (error) {
      _setMessage(
        'errorImportFailed',
        params: <String, Object?>{'error': error},
      );
      return imported;
    } finally {
      _setBusy(false);
    }
  }

  Future<void> deleteWord(WordEntry word) async {
    final selected = _selectedWordbook;
    if (selected == null) return;
    if (selected.path == 'builtin:task') {
      do {
        if (!await _prepareTaskMutation()) return;
      } while (_taskMutationNeedsRetry);
    }
    _setBusy(true);
    try {
      _wordbookRepository.deleteWord(selected.id, word.word);
      await _reloadWordbooks(
        keepCurrentSelection: true,
        preloadSelectedWords: false,
      );
      await selectWordbook(_selectedWordbook);
      await _syncSpecialWordbooks();
    } catch (error) {
      _setMessage(
        'errorDeleteWordFailed',
        params: <String, Object?>{'error': error},
      );
    } finally {
      _setBusy(false);
    }
  }

  Future<void> toggleFavorite(WordEntry word) async {
    final favoritesBook = _wordbooks
        .where((item) => item.path == 'builtin:favorites')
        .cast<Wordbook?>()
        .firstOrNull;
    if (favoritesBook == null) return;

    final referenceKey = word.collectionReferenceKey;
    final wasFavorite = _favorites.contains(referenceKey);
    final previousFavorites = Set<String>.from(_favorites);
    final previousWordbooks = List<Wordbook>.from(_wordbooks);
    final previousSelectedWordbook = _selectedWordbook;
    final previousWords = _wordsBeforeCollectionMutation(favoritesBook.id);
    final previousLoadedWordbookId = _loadedWordbookId;
    final previousCurrentWordIndex = _currentWordIndex;

    final nextFavorites = Set<String>.from(_favorites);
    if (wasFavorite) {
      nextFavorites.remove(referenceKey);
    } else {
      nextFavorites.add(referenceKey);
    }
    _favorites = nextFavorites;
    _persistSpecialWordSet('favorites', _favorites);
    _updateWordbookCount(favoritesBook.path, wasFavorite ? -1 : 1);
    _refreshSelectedSpecialWordbook(
      favoritesBook,
      optimisticWord: word,
      optimisticAdded: !wasFavorite,
    );
    _notifyStateChanged();

    try {
      if (wasFavorite) {
        _wordbookRepository.deleteWordByEntryIdentity(favoritesBook.id, word);
      } else {
        _wordbookRepository.upsertWord(favoritesBook.id, word.toPayload());
      }
      _refreshSelectedSpecialWordbook(favoritesBook);
      _persistSpecialWordSet('favorites', _favorites);
      _notifyStateChanged();
    } catch (error) {
      _favorites = previousFavorites;
      _persistSpecialWordSet('favorites', _favorites);
      _restoreWordbookSnapshot(
        wordbooks: previousWordbooks,
        selectedWordbook: previousSelectedWordbook,
        words: previousWords,
        loadedWordbookId: previousLoadedWordbookId,
        currentWordIndex: previousCurrentWordIndex,
      );
      _setMessage(
        'errorFavoriteOperationFailed',
        params: <String, Object?>{'error': error},
      );
      _notifyStateChanged();
    }
  }

  Future<void> toggleTaskWord(WordEntry word) async {
    await _changeTaskWord(word);
  }

  Future<bool> _changeTaskWord(WordEntry word, {bool addOnly = false}) async {
    do {
      if (!await _prepareTaskMutation()) return false;
    } while (_taskMutationNeedsRetry);
    if (_disposed) return false;
    final taskBook = _wordbooks
        .where((item) => item.path == 'builtin:task')
        .cast<Wordbook?>()
        .firstOrNull;
    if (taskBook == null) return false;

    final referenceKey = word.collectionReferenceKey;
    final wasTaskWord = _taskWords.contains(referenceKey);
    if (addOnly && wasTaskWord) return false;
    final previousTaskWords = Set<String>.from(_taskWords);
    final previousWordbooks = List<Wordbook>.from(_wordbooks);
    final previousSelectedWordbook = _selectedWordbook;
    final previousWords = _wordsBeforeCollectionMutation(taskBook.id);
    final previousLoadedWordbookId = _loadedWordbookId;
    final previousCurrentWordIndex = _currentWordIndex;

    final nextTaskWords = Set<String>.from(_taskWords);
    if (wasTaskWord) {
      nextTaskWords.remove(referenceKey);
    } else {
      nextTaskWords.add(referenceKey);
    }
    _taskWords = nextTaskWords;
    _persistSpecialWordSet('taskWords', _taskWords);
    _updateWordbookCount(taskBook.path, wasTaskWord ? -1 : 1);
    _refreshSelectedSpecialWordbook(
      taskBook,
      optimisticWord: word,
      optimisticAdded: !wasTaskWord,
    );
    _notifyStateChanged();

    try {
      if (wasTaskWord) {
        _wordbookRepository.deleteWordByEntryIdentity(taskBook.id, word);
      } else {
        _wordbookRepository.upsertWord(taskBook.id, word.toPayload());
      }
      _refreshSelectedSpecialWordbook(taskBook);
      _persistSpecialWordSet('taskWords', _taskWords);
      _notifyStateChanged();
      return true;
    } catch (error) {
      _taskWords = previousTaskWords;
      _persistSpecialWordSet('taskWords', _taskWords);
      _restoreWordbookSnapshot(
        wordbooks: previousWordbooks,
        selectedWordbook: previousSelectedWordbook,
        words: previousWords,
        loadedWordbookId: previousLoadedWordbookId,
        currentWordIndex: previousCurrentWordIndex,
      );
      _setMessage(
        'errorTaskOperationFailed',
        params: <String, Object?>{'error': error},
      );
      _notifyStateChanged();
      return false;
    }
  }

  Future<void> clearTaskWordbook() async {
    do {
      if (!await _prepareTaskMutation()) return;
    } while (_taskMutationNeedsRetry);
    final taskBook = _wordbooks
        .where((item) => item.path == 'builtin:task')
        .cast<Wordbook?>()
        .firstOrNull;
    if (taskBook == null) return;
    _setBusy(true);
    try {
      _wordbookRepository.clearWordbook(taskBook.id);
      await _syncSpecialWordbooks();
      if (_disposed) return;
      await _reloadWordbooks(keepCurrentSelection: true);
    } catch (error) {
      _setMessage(
        'errorClearTaskWordbookFailed',
        params: <String, Object?>{'error': error},
      );
    } finally {
      _setBusy(false);
    }
  }

  Future<void> exportTaskWordbook(String name) async {
    final taskBook = _wordbooks
        .where((item) => item.path == 'builtin:task')
        .cast<Wordbook?>()
        .firstOrNull;
    if (taskBook == null) return;
    _setBusy(true);
    try {
      final exportedId = _wordbookRepository.exportWordbook(taskBook.id, name);
      await _reloadWordbooks(
        keepCurrentSelection: false,
        preloadSelectedWords: false,
      );
      final exported = _wordbooks
          .where((item) => item.id == exportedId)
          .cast<Wordbook?>()
          .firstOrNull;
      if (exported != null) {
        await selectWordbook(exported);
      }
      await _syncSpecialWordbooks();
    } catch (error) {
      _setMessage(
        'errorExportFailed',
        params: <String, Object?>{'error': error},
      );
    } finally {
      _setBusy(false);
    }
  }

  Future<void> mergeWordbooks({
    required int sourceWordbookId,
    required int targetWordbookId,
    required bool deleteSourceAfterMerge,
  }) async {
    _setBusy(true, messageKey: 'busyMergingWordbooks');
    try {
      await _createSafetyBackup(reason: 'merge_wordbooks');
      _wordbookRepository.mergeWordbooks(
        sourceWordbookId: sourceWordbookId,
        targetWordbookId: targetWordbookId,
        deleteSourceAfterMerge: deleteSourceAfterMerge,
      );
      await _reloadWordbooks(keepCurrentSelection: true);
      await _syncSpecialWordbooks();
    } catch (error) {
      _setMessage(
        'errorMergeFailed',
        params: <String, Object?>{'error': error},
      );
    } finally {
      _setBusy(false);
    }
  }

  Future<bool> resetUserData() async {
    _setBusy(true, messageKey: 'busyResettingUserData');
    try {
      await _createSafetyBackup(reason: 'reset_user_data');
      await stop();
      _focusService.stop(saveProgress: false);
      await _ambient.reset();
      await _maintenanceRepository.resetUserData();

      _message = null;
      _messageParams = const <String, Object?>{};
      _searchQuery = '';
      _searchMode = SearchMode.all;
      _wordbookSearchStore.cancel();
      _favorites = <String>{};
      _taskWords = <String>{};
      await _reloadPersistentStateAfterDatabaseChange();
      _notifyStateChanged();
      return true;
    } catch (error, stackTrace) {
      _log.e(
        'app_state',
        'reset user data failed',
        error: error,
        stackTrace: stackTrace,
      );
      _setMessage(
        'errorResetUserDataFailed',
        params: <String, Object?>{'error': error},
      );
      _notifyStateChanged();
      return false;
    } finally {
      _setBusy(false);
    }
  }

  void updateConfig(PlayConfig config) {
    _config = config;
    _settings.savePlayConfig(config);
    _playback.updateRuntimeConfig(config);
    _notifyStateChanged();
  }

  Future<void> play() => _playImpl();

  Future<void> preparePlay() => _preparePlayImpl();

  Future<void> startPreparedPlay() => _startPreparedPlayImpl();

  Future<void> pauseOrResume() => _pauseOrResumeImpl();

  Future<void> stop() => _stopPlaybackImpl();

  Future<void> skipCurrentWord() => _skipCurrentWordImpl();

  Future<void> playPreviousWord() => _playPreviousWordImpl();

  Future<void> playNextWord() => _playNextWordImpl();

  Future<void> jumpToPlayingWordbook() => _jumpToPlayingWordbookImpl();

  Future<void> playCurrentWordbook() => _playCurrentWordbookImpl();

  Future<bool> loadSelectedWordbook() => _loadSelectedWordbookImpl();

  Future<void> movePlaybackPreviousWord() => _movePlaybackPreviousWordImpl();

  Future<void> movePlaybackNextWord() => _movePlaybackNextWordImpl();

  Future<void> movePlaybackToWord(WordEntry entry) =>
      _movePlaybackToWordImpl(entry);

  void rememberPlaybackProgress([WordEntry? entry]) =>
      _rememberPlaybackProgressImpl(entry, immediate: true);

  void flushPendingPersistence() {
    _flushDeferredPersistence();
  }

  bool restorePlaybackProgressForSelectedWordbook() =>
      _restorePlaybackProgressForSelectedWordbookImpl();

  bool jumpByInitial(String initial) {
    final selectedWordbook = _selectedWordbook;
    if (selectedWordbook == null) return false;
    final entry = _wordbookRepository.findJumpWordByInitial(
      selectedWordbook.id,
      initial: initial,
      query: _searchQuery,
      mode: _searchMode.name,
    );
    if (entry == null) return false;
    _setCurrentWordByEntry(entry);
    resetTestModeProgress();
    _notifyStateChanged();
    return true;
  }

  bool jumpByPrefix(String rawPrefix) {
    final selectedWordbook = _selectedWordbook;
    if (selectedWordbook == null) return false;
    final entry = _wordbookRepository.findJumpWordByPrefix(
      selectedWordbook.id,
      prefix: rawPrefix,
      query: _searchQuery,
      mode: _searchMode.name,
    );
    if (entry == null) return false;
    _setCurrentWordByEntry(entry);
    resetTestModeProgress();
    _notifyStateChanged();
    return true;
  }

  Future<void> previewPronunciation(String word) async {
    await _previewPronunciation(word);
  }

  Future<bool> replayStudySpeech(String text) => _replayStudySpeech(text);

  Future<bool> _previewPronunciation(
    String word, {
    bool showMessage = true,
    bool Function()? isActive,
  }) async {
    final target = word.trim();
    if (_disposed ||
        _lexiconUpdateActive ||
        lexiconMaintenanceActive ||
        target.isEmpty) {
      return false;
    }
    final generation = ++_pronunciationPreviewGeneration;
    bool isCurrent() =>
        !_disposed &&
        generation == _pronunciationPreviewGeneration &&
        (isActive?.call() ?? true);
    final configSnapshot = _config;
    final isRemotePreview =
        configSnapshot.tts.provider != TtsProviderType.local;
    try {
      await _playback.speakText(target, configSnapshot);
      return isCurrent();
    } catch (error, stackTrace) {
      if (!isCurrent()) return false;
      _log.e(
        'app_state',
        'preview pronunciation failed',
        error: error,
        stackTrace: stackTrace,
        data: <String, Object?>{
          'provider': configSnapshot.tts.provider.name,
          'word': target,
        },
      );

      if (showMessage) {
        _setMessage(
          'errorInitFailed',
          params: <String, Object?>{'error': 'preview pronunciation: $error'},
        );
        _notifyStateChanged();
      }
      // Error listeners may synchronously start another preview or stop playback.
      if (!isRemotePreview || !isCurrent()) {
        return false;
      }

      final fallbackConfig = configSnapshot.copyWith(
        tts: configSnapshot.tts.copyWith(
          provider: TtsProviderType.local,
          voice: configSnapshot.tts.localVoice,
          model: null,
          apiKey: null,
          baseUrl: null,
          appId: null,
        ),
      );
      try {
        await _playback.speakText(target, fallbackConfig);
        return isCurrent();
      } catch (fallbackError, fallbackStackTrace) {
        if (!isCurrent()) return false;
        _log.e(
          'app_state',
          'preview pronunciation local fallback failed',
          error: fallbackError,
          stackTrace: fallbackStackTrace,
          data: <String, Object?>{
            'remoteProvider': configSnapshot.tts.provider.name,
            'word': target,
          },
        );
        if (showMessage) {
          _setMessage(
            'errorInitFailed',
            params: <String, Object?>{
              'error':
                  'preview pronunciation: $error; local fallback: $fallbackError',
            },
          );
          _notifyStateChanged();
        }
        return false;
      }
    }
  }

  Future<List<String>> fetchLocalTtsVoices() async {
    try {
      final voices = await _playback.getLocalVoices();
      return voices;
    } catch (error, stackTrace) {
      _log.e(
        'app_state',
        'fetch local voices failed',
        error: error,
        stackTrace: stackTrace,
      );
      return const <String>[];
    }
  }

  Future<int> getApiTtsCacheSizeBytes() async {
    try {
      return await _playback.getApiTtsCacheSizeBytes();
    } catch (error, stackTrace) {
      _log.e(
        'app_state',
        'get api tts cache size failed',
        error: error,
        stackTrace: stackTrace,
      );
      return 0;
    }
  }

  Future<void> clearApiTtsCache() async {
    try {
      await _playback.clearApiTtsCache();
    } catch (error, stackTrace) {
      _log.e(
        'app_state',
        'clear api tts cache failed',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  static final List<MapEntry<RegExp, String>> _latinFoldRules =
      <MapEntry<RegExp, String>>[
        MapEntry(RegExp(r'[áàâãäåāăą]'), 'a'),
        MapEntry(RegExp(r'[çćčĉċ]'), 'c'),
        MapEntry(RegExp(r'[ďđ]'), 'd'),
        MapEntry(RegExp(r'[éèêëēĕėęě]'), 'e'),
        MapEntry(RegExp(r'[íìîïīĭįı]'), 'i'),
        MapEntry(RegExp(r'[ñńňņŋ]'), 'n'),
        MapEntry(RegExp(r'[óòôõöøōŏő]'), 'o'),
        MapEntry(RegExp(r'[úùûüũūŭůűų]'), 'u'),
        MapEntry(RegExp(r'[ýÿŷ]'), 'y'),
        MapEntry(RegExp(r'[ß]'), 'ss'),
        MapEntry(RegExp(r'[æ]'), 'ae'),
        MapEntry(RegExp(r'[œ]'), 'oe'),
        MapEntry(RegExp(r'[脿谩芒茫盲氓膩膬膮]'), 'a'),
        MapEntry(RegExp(r'[莽膰膷]'), 'c'),
        MapEntry(RegExp(r'[膹膽]'), 'd'),
        MapEntry(RegExp(r'[猫茅锚毛膿臅臈臋臎脡]'), 'e'),
        MapEntry(RegExp(r'[茠]'), 'f'),
        MapEntry(RegExp(r'[臐臒摹模]'), 'g'),
        MapEntry(RegExp(r'[磨魔]'), 'h'),
        MapEntry(RegExp(r'[矛铆卯茂末墨沫寞谋]'), 'i'),
        MapEntry(RegExp(r'[牡]'), 'j'),
        MapEntry(RegExp(r'[姆]'), 'k'),
        MapEntry(RegExp(r'[暮募木艂]'), 'l'),
        MapEntry(RegExp(r'[帽艅艈艌]'), 'n'),
        MapEntry(RegExp(r'[貌贸么玫枚酶艒艔艖]'), 'o'),
        MapEntry(RegExp(r'[艜艞艡]'), 'r'),
        MapEntry(RegExp(r'[艣艥艧拧]'), 's'),
        MapEntry(RegExp(r'[牛钮脓]'), 't'),
        MapEntry(RegExp(r'[霉煤没眉农奴怒暖疟懦]'), 'u'),
        MapEntry(RegExp(r'[诺]'), 'w'),
        MapEntry(RegExp(r'[媒每欧]'), 'y'),
        MapEntry(RegExp(r'[藕偶啪]'), 'z'),
        MapEntry(RegExp(r'[脽]'), 'ss'),
        MapEntry(RegExp(r'[忙]'), 'ae'),
        MapEntry(RegExp(r'[艙]'), 'oe'),
      ];

  static final List<MapEntry<RegExp, String>> _pronunciationReplacements =
      <MapEntry<RegExp, String>>[
        MapEntry(RegExp(r"\bcan't\b"), 'cannot'),
        MapEntry(RegExp(r"\bwon't\b"), 'will not'),
        MapEntry(RegExp(r"\bi'm\b"), 'i am'),
        MapEntry(RegExp(r"\bit's\b"), 'it is'),
        MapEntry(RegExp(r"\bthey're\b"), 'they are'),
        MapEntry(RegExp(r"\bwe're\b"), 'we are'),
        MapEntry(RegExp(r"\byou're\b"), 'you are'),
        MapEntry(RegExp(r'\bgonna\b'), 'going to'),
        MapEntry(RegExp(r'\bwanna\b'), 'want to'),
        MapEntry(RegExp(r'\bkinda\b'), 'kind of'),
        MapEntry(RegExp(r'\bsorta\b'), 'sort of'),
      ];
  static final RegExp _pronunciationTokenCharPattern = RegExp(
    r"[\p{L}\p{N}']",
    unicode: true,
  );
  static const Set<String> _pronunciationFillerTokens = <String>{
    'uh',
    'um',
    'ah',
    'huh',
    'mm',
    'er',
    'hmm',
    '嗯',
    '啊',
    '呃',
    '额',
    '哦',
    '噢',
    '诶',
  };

  @visibleForTesting
  static List<WordEntry> filterWords({
    required List<WordEntry> words,
    required String query,
    required SearchMode mode,
  }) {
    final normalizedQuery = search_text.normalizeSearchText(query);
    if (normalizedQuery.isEmpty) return words;
    final fuzzyPattern = search_text.buildFuzzyPattern(normalizedQuery);

    return words
        .where((word) {
          final wordText = search_text.normalizeSearchText(word.word);
          final meaningText = search_text.normalizeSearchText(
            word.searchMeaningText,
          );
          final detailsText = search_text.normalizeSearchText(
            word.searchDetailsText,
          );
          final compactWordText = wordText.replaceAll(' ', '');
          final compactDetailsText = detailsText.replaceAll(' ', '');

          switch (mode) {
            case SearchMode.word:
              return wordText.contains(normalizedQuery);
            case SearchMode.meaning:
              return meaningText.contains(normalizedQuery) ||
                  detailsText.contains(normalizedQuery);
            case SearchMode.fuzzy:
              if (fuzzyPattern == null) return false;
              return fuzzyPattern.hasMatch(compactWordText) ||
                  fuzzyPattern.hasMatch(compactDetailsText);
            case SearchMode.all:
              return wordText.contains(normalizedQuery) ||
                  meaningText.contains(normalizedQuery) ||
                  detailsText.contains(normalizedQuery);
          }
        })
        .toList(growable: false);
  }

  @visibleForTesting
  static int findJumpIndexByInitial(
    List<WordEntry> scopedWords,
    String initial,
  ) {
    final normalized = initial.trim().toUpperCase();
    if (normalized.isEmpty) return -1;
    return scopedWords.indexWhere(
      (entry) => search_text.wordInitialBucket(entry.word) == normalized,
    );
  }

  @visibleForTesting
  static int findJumpIndexByPrefix(List<WordEntry> scopedWords, String prefix) {
    final normalizedPrefix = search_text.normalizeJumpText(prefix);
    if (normalizedPrefix.isEmpty) return -1;
    return scopedWords.indexWhere(
      (entry) => search_text
          .normalizeJumpText(entry.word)
          .startsWith(normalizedPrefix),
    );
  }

  @visibleForTesting
  static PronunciationComparison comparePronunciationTexts({
    required String expected,
    required String recognized,
  }) {
    final expectedWords = _normalizePronunciationText(expected);
    final recognizedWords = _normalizePronunciationText(recognized);
    final expectedChars = expectedWords.join('');
    final recognizedChars = recognizedWords.join('');

    if (expectedWords.isEmpty && recognizedWords.isEmpty) {
      return const PronunciationComparison(
        isCorrect: false,
        similarity: 0,
        differences: <String>[],
      );
    }

    final tokenDistance = _weightedTokenDistance(
      expectedWords,
      recognizedWords,
    );
    final tokenDenominator = math
        .max(expectedWords.length, recognizedWords.length)
        .toDouble();
    final tokenSimilarity = tokenDenominator == 0
        ? 0.0
        : (1 - tokenDistance / tokenDenominator).clamp(0.0, 1.0);

    final charDistance = _levenshteinDistance(
      expectedChars.split(''),
      recognizedChars.split(''),
    );
    final charDenominator = math.max(
      expectedChars.length,
      recognizedChars.length,
    );
    final charSimilarity = charDenominator == 0
        ? 0.0
        : (1 - charDistance / charDenominator).clamp(0.0, 1.0);

    final similarity = (tokenSimilarity * 0.7 + charSimilarity * 0.3).clamp(
      0.0,
      1.0,
    );
    final tokenCount = math.max(expectedWords.length, recognizedWords.length);
    final minSimilarity = tokenCount <= 2
        ? 0.9
        : (tokenCount <= 4 ? 0.86 : 0.82);
    final minTokenSimilarity = tokenCount <= 2
        ? 0.86
        : (tokenCount <= 4 ? 0.82 : 0.78);
    final differences = _buildPronunciationDifferences(
      expectedWords,
      recognizedWords,
    );

    return PronunciationComparison(
      isCorrect:
          similarity >= minSimilarity && tokenSimilarity >= minTokenSimilarity,
      similarity: similarity,
      differences: differences,
    );
  }

  static String _foldLatinDiacritics(String text) {
    var output = text;
    for (final rule in _latinFoldRules) {
      output = output.replaceAll(rule.key, rule.value);
    }
    return output;
  }

  static List<String> _normalizePronunciationText(String text) {
    var normalized = _foldLatinDiacritics(
      text.toLowerCase().replaceAll(RegExp(r'[’`´]'), "'"),
    );
    for (final replacement in _pronunciationReplacements) {
      normalized = normalized.replaceAll(replacement.key, replacement.value);
    }
    normalized = normalized
        .replaceAll(RegExp(r"[^\p{L}\p{N}\s']", unicode: true), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (normalized.isEmpty) return const <String>[];

    return _tokenizePronunciation(normalized)
        .map(_normalizePronunciationToken)
        .where((item) => item.isNotEmpty && !_isFillerPronunciationToken(item))
        .toList(growable: false);
  }

  static List<String> _tokenizePronunciation(String text) {
    final tokens = <String>[];
    final buffer = StringBuffer();

    void flushBuffer() {
      if (buffer.isEmpty) return;
      tokens.add(buffer.toString());
      buffer.clear();
    }

    for (final rune in text.runes) {
      final char = String.fromCharCode(rune);
      if (_isCjkLikeCodePoint(rune)) {
        flushBuffer();
        tokens.add(char);
        continue;
      }
      if (_pronunciationTokenCharPattern.hasMatch(char)) {
        buffer.write(char);
        continue;
      }
      flushBuffer();
    }

    flushBuffer();
    return tokens;
  }

  static bool _isFillerPronunciationToken(String token) {
    return _pronunciationFillerTokens.contains(token);
  }

  static bool _isCjkLikeCodePoint(int rune) {
    return (rune >= 0x4E00 && rune <= 0x9FFF) ||
        (rune >= 0x3400 && rune <= 0x4DBF) ||
        (rune >= 0x3040 && rune <= 0x309F) ||
        (rune >= 0x30A0 && rune <= 0x30FF) ||
        (rune >= 0xAC00 && rune <= 0xD7AF) ||
        (rune >= 0x1100 && rune <= 0x11FF);
  }

  static String _normalizePronunciationToken(String token) {
    var text = token.trim();
    if (text.isEmpty) return '';
    text = text.replaceAll(RegExp(r"^'+|'+$"), '');
    if (text.isEmpty) return '';

    if (text.endsWith("'s") && text.length > 3) {
      text = text.substring(0, text.length - 2);
    }
    if (text.endsWith('ies') && text.length > 4) {
      return '${text.substring(0, text.length - 3)}y';
    }
    if (text.endsWith('ing') && text.length > 5) {
      var stem = text.substring(0, text.length - 3);
      if (stem.length >= 2 && stem[stem.length - 1] == stem[stem.length - 2]) {
        stem = stem.substring(0, stem.length - 1);
      }
      return stem;
    }
    if (text.endsWith('ed') && text.length > 4) {
      var stem = text.substring(0, text.length - 2);
      if (stem.endsWith('i') && stem.length > 2) {
        stem = '${stem.substring(0, stem.length - 1)}y';
      }
      return stem;
    }
    if (text.endsWith('es') && text.length > 4) {
      return text.substring(0, text.length - 2);
    }
    if (text.endsWith('s') && text.length > 3 && !text.endsWith('ss')) {
      return text.substring(0, text.length - 1);
    }
    return text;
  }

  static int _levenshteinDistance(List<String> left, List<String> right) {
    final rows = left.length + 1;
    final cols = right.length + 1;
    final matrix = List<List<int>>.generate(
      rows,
      (_) => List<int>.filled(cols, 0),
      growable: false,
    );

    for (var i = 0; i < rows; i++) {
      matrix[i][0] = i;
    }
    for (var j = 0; j < cols; j++) {
      matrix[0][j] = j;
    }

    for (var i = 1; i < rows; i++) {
      for (var j = 1; j < cols; j++) {
        final cost = left[i - 1] == right[j - 1] ? 0 : 1;
        final deletion = matrix[i - 1][j] + 1;
        final insertion = matrix[i][j - 1] + 1;
        final substitution = matrix[i - 1][j - 1] + cost;
        matrix[i][j] = deletion < insertion
            ? (deletion < substitution ? deletion : substitution)
            : (insertion < substitution ? insertion : substitution);
      }
    }

    return matrix[rows - 1][cols - 1];
  }

  static double _weightedTokenDistance(List<String> left, List<String> right) {
    final rows = left.length + 1;
    final cols = right.length + 1;
    final matrix = List<List<double>>.generate(
      rows,
      (_) => List<double>.filled(cols, 0),
      growable: false,
    );

    for (var i = 0; i < rows; i++) {
      matrix[i][0] = i.toDouble();
    }
    for (var j = 0; j < cols; j++) {
      matrix[0][j] = j.toDouble();
    }

    for (var i = 1; i < rows; i++) {
      for (var j = 1; j < cols; j++) {
        final substitutionCost =
            1 - _tokenSimilarity(left[i - 1], right[j - 1]);
        final deletion = matrix[i - 1][j] + 1;
        final insertion = matrix[i][j - 1] + 1;
        final substitution = matrix[i - 1][j - 1] + substitutionCost;
        matrix[i][j] = math.min(deletion, math.min(insertion, substitution));
      }
    }

    return matrix[rows - 1][cols - 1];
  }

  static double _tokenSimilarity(String left, String right) {
    if (left == right) return 1;
    if (left.isEmpty || right.isEmpty) return 0;
    final charDistance = _levenshteinDistance(left.split(''), right.split(''));
    final denominator = math.max(left.length, right.length);
    if (denominator == 0) return 1;
    return (1 - charDistance / denominator).clamp(0.0, 1.0);
  }

  static List<String> _buildPronunciationDifferences(
    List<String> expectedWords,
    List<String> recognizedWords,
  ) {
    final rows = expectedWords.length + 1;
    final cols = recognizedWords.length + 1;
    final matrix = List<List<int>>.generate(
      rows,
      (_) => List<int>.filled(cols, 0),
      growable: false,
    );

    for (var i = 0; i < rows; i++) {
      matrix[i][0] = i;
    }
    for (var j = 0; j < cols; j++) {
      matrix[0][j] = j;
    }

    for (var i = 1; i < rows; i++) {
      for (var j = 1; j < cols; j++) {
        final similarity = _tokenSimilarity(
          expectedWords[i - 1],
          recognizedWords[j - 1],
        );
        final cost = similarity >= 0.92 ? 0 : 1;
        final deletion = matrix[i - 1][j] + 1;
        final insertion = matrix[i][j - 1] + 1;
        final substitution = matrix[i - 1][j - 1] + cost;
        matrix[i][j] = deletion < insertion
            ? (deletion < substitution ? deletion : substitution)
            : (insertion < substitution ? insertion : substitution);
      }
    }

    final differences = <String>[];
    var i = expectedWords.length;
    var j = recognizedWords.length;
    while (i > 0 || j > 0) {
      if (i > 0 &&
          j > 0 &&
          expectedWords[i - 1] == recognizedWords[j - 1] &&
          matrix[i][j] == matrix[i - 1][j - 1]) {
        i -= 1;
        j -= 1;
        continue;
      }

      if (i > 0 && j > 0 && matrix[i][j] == matrix[i - 1][j - 1] + 1) {
        differences.add(
          'replace::${expectedWords[i - 1]}::${recognizedWords[j - 1]}',
        );
        i -= 1;
        j -= 1;
        continue;
      }

      if (i > 0 && matrix[i][j] == matrix[i - 1][j] + 1) {
        differences.add('missing::${expectedWords[i - 1]}');
        i -= 1;
        continue;
      }

      if (j > 0 && matrix[i][j] == matrix[i][j - 1] + 1) {
        differences.add('extra::${recognizedWords[j - 1]}');
        j -= 1;
        continue;
      }

      if (i > 0) {
        differences.add('missing::${expectedWords[i - 1]}');
        i -= 1;
      } else if (j > 0) {
        differences.add('extra::${recognizedWords[j - 1]}');
        j -= 1;
      }
    }

    return differences.reversed.take(12).toList(growable: false);
  }

  Future<void> _reloadWordbooks({
    required bool keepCurrentSelection,
    // null preserves a loaded scope; false only preloads small books before
    // an imminent explicit selection; true requests loading regardless.
    bool? preloadSelectedWords,
  }) async {
    final selectedId = keepCurrentSelection ? _selectedWordbook?.id : null;
    _wordbooks = _wordbookRepository
        .getWordbooks()
        .map(_withLocalizedBuiltinName)
        .toList(growable: false);

    Wordbook? nextSelection;
    if (selectedId != null) {
      nextSelection = _wordbooks
          .where((book) => book.id == selectedId)
          .cast<Wordbook?>()
          .firstOrNull;
    }
    nextSelection ??= _wordbooks
        .where((book) => !book.isSpecial && book.wordCount > 0)
        .cast<Wordbook?>()
        .firstOrNull;
    nextSelection ??= _wordbooks.isEmpty ? null : _wordbooks.first;
    _selectedWordbook = nextSelection;

    final selectedWordbook = _selectedWordbook;
    final shouldLoadSelectedWords = switch (selectedWordbook) {
      null => false,
      _ when preloadSelectedWords == true => true,
      final wordbook
          when preloadSelectedWords == null &&
              _loadedWordbookId == wordbook.id =>
        true,
      final wordbook => _shouldEagerLoadWordbookOnStartup(wordbook),
    };

    if (selectedWordbook != null && shouldLoadSelectedWords) {
      _setWords(await _queryWordbookEntriesAsync(selectedWordbook));
      final restoredIndex = _playbackProgressIndexForWordbook(selectedWordbook);
      final restoredEntries = _searchQuery.trim().isEmpty
          ? _words
          : _scopeWords;
      if (restoredIndex >= 0 && restoredIndex < restoredEntries.length) {
        final target = (_searchQuery.trim().isEmpty
            ? _words
            : _scopeWords)[restoredIndex];
        _setCurrentWordByEntry(target);
      } else if (_currentWordIndex >= _words.length) {
        _currentWordIndex = _words.isEmpty ? 0 : (_words.length - 1);
      }
      _ensureCurrentWordInScope();
    } else {
      _clearSelectedWordbookWords();
      _currentWordIndex = 0;
    }
    _notifyStateChanged();
  }

  void _setWords(List<WordEntry> nextWords) =>
      LearningPerformanceTrace.sync('wordbook.publish', () {
        final transient = _transientCurrentWord;
        _clearHydratedWordCache();
        _words = nextWords;
        _loadedWordbookId = _selectedWordbook?.id;
        if (transient != null) {
          final index = _indexOfWordEntry(nextWords, transient);
          if (index >= 0) {
            _currentWordIndex = index;
          }
        }
        _transientCurrentWord = null;
        LearningPerformanceTrace.sync(
          'wordbook.progress_cache',
          () => _refreshWordMemoryProgressCache(nextWords),
        );
        _wordsVersion += 1;
        _invalidateVisibleWordsCache();
      });

  void _clearSelectedWordbookWords() {
    _clearHydratedWordCache();
    _words = const <WordEntry>[];
    _loadedWordbookId = null;
    _transientCurrentWord = null;
    _refreshWordMemoryProgressCache(_words);
    _wordsVersion += 1;
    _invalidateVisibleWordsCache();
  }

  void _invalidateVisibleWordsCache() {
    _visibleWordsCache = null;
    _visibleWordsCacheVersion = -1;
    _visibleWordsCacheQuery = '';
    _visibleWordsCacheMode = SearchMode.all;
    _deferredWordbookPageCache.clear();
    _deferredWordbookPageCompleteKeys.clear();
    _deferredWordbookCursors.clear();
    _visibleWordCountCacheSignature = '';
    _visibleWordCountCacheValue = null;
  }

  void _persistSpecialWordSet(String settingKey, Set<String> values) {
    _settings.saveStringSet(settingKey, values);
  }

  void _updateWordbookCount(String path, int delta) {
    if (delta == 0 || _wordbooks.isEmpty) return;
    _wordbooks = _wordbooks
        .map((item) {
          if (item.path != path) return item;
          final updated = Wordbook(
            id: item.id,
            name: item.name,
            path: item.path,
            wordCount: math.max(0, item.wordCount + delta),
            createdAt: item.createdAt,
          );
          if (_selectedWordbook?.id == item.id) {
            _selectedWordbook = updated;
          }
          return updated;
        })
        .toList(growable: false);
    _invalidateVisibleWordsCache();
  }

  void _refreshSelectedSpecialWordbook(
    Wordbook specialWordbook, {
    WordEntry? optimisticWord,
    bool? optimisticAdded,
  }) {
    if (_selectedWordbook?.id != specialWordbook.id) return;

    if (optimisticWord != null && optimisticAdded != null) {
      final nextWords = List<WordEntry>.from(_words);
      if (optimisticAdded) {
        final alreadyExists = nextWords.any(
          (item) =>
              item.collectionReferenceKey ==
              optimisticWord.collectionReferenceKey,
        );
        if (!alreadyExists) {
          nextWords.insert(
            0,
            optimisticWord.schemaVersion == 'pipeline.v2.0'
                ? optimisticWord
                : optimisticWord.copyWith(wordbookId: specialWordbook.id),
          );
        }
      } else {
        nextWords.removeWhere(
          (item) =>
              item.collectionReferenceKey ==
              optimisticWord.collectionReferenceKey,
        );
      }
      _setWords(nextWords);
    } else {
      _setWords(_wordbookRepository.getWords(specialWordbook.id));
    }

    if (_currentWordIndex >= _words.length) {
      _currentWordIndex = _words.isEmpty ? 0 : (_words.length - 1);
    }
    _ensureCurrentWordInScope();
  }

  void _restoreWordbookSnapshot({
    required List<Wordbook> wordbooks,
    required Wordbook? selectedWordbook,
    required List<WordEntry> words,
    required int? loadedWordbookId,
    required int currentWordIndex,
  }) {
    _wordbooks = wordbooks;
    _selectedWordbook = selectedWordbook;
    _setWords(words);
    // A selection may already point at a new book whose read is still pending.
    _loadedWordbookId = loadedWordbookId;
    _currentWordIndex = currentWordIndex;
    if (_currentWordIndex >= _words.length) {
      _currentWordIndex = _words.isEmpty ? 0 : (_words.length - 1);
    }
    _ensureCurrentWordInScope();
  }

  List<WordEntry> get _scopeWords {
    return visibleWords;
  }

  List<WordEntry> practiceBatchSourceWords(PracticeRoundSource source) {
    return switch (source) {
      PracticeRoundSource.currentScope => visibleWords,
      PracticeRoundSource.wholeWordbook => _words,
      PracticeRoundSource.wrongNotebook => practiceWrongNotebookEntries,
      PracticeRoundSource.taskWords => practiceTaskEntries,
      PracticeRoundSource.favorites => practiceFavoriteEntries,
      PracticeRoundSource.recentWeak => recentWeakWordEntries,
    };
  }

  void _setCurrentWordByEntry(WordEntry entry) {
    final index = _indexOfWordEntry(_words, entry);
    if (index >= 0) {
      _currentWordIndex = index;
      _transientCurrentWord = null;
      return;
    }
    // Fallback for legacy records without stable ids/content.
    final fallback = _words.indexWhere((item) => item.word == entry.word);
    if (fallback >= 0) {
      _currentWordIndex = fallback;
      return;
    }
    _transientCurrentWord = entry;
  }

  void _ensureCurrentWordInScope() {
    if (_words.isEmpty) {
      _currentWordIndex = 0;
      return;
    }
    if (_currentWordIndex < 0 || _currentWordIndex >= _words.length) {
      _currentWordIndex = 0;
    }

    final scoped = _scopeWords;
    if (scoped.isEmpty) return;

    final currentEntry = _words[_currentWordIndex];
    final inScope = _indexOfWordEntry(scoped, currentEntry) >= 0;
    if (inScope) return;
    _setCurrentWordByEntry(scoped.first);
  }

  Map<int, int> _ensureWordsIdIndex() {
    if (_wordsIdIndex != null && _wordsIdIndexVersion == _wordsVersion) {
      return _wordsIdIndex!;
    }
    final index = <int, int>{};
    for (var i = 0; i < _words.length; i += 1) {
      final id = _words[i].id;
      if (id != null && id > 0) {
        index.putIfAbsent(id, () => i);
      }
    }
    _wordsIdIndex = index;
    _wordsIdIndexVersion = _wordsVersion;
    return index;
  }

  Iterable<int> _wordIdsFor(List<WordEntry> entries) =>
      entries is IndexedWordEntries
      ? entries.orderedIds
      : entries.map((entry) => entry.id).whereType<int>().where((id) => id > 0);

  int _indexOfWordEntry(List<WordEntry> entries, WordEntry target) {
    if (entries is IndexedWordEntries) {
      final id = target.id;
      if (id != null && id > 0) return entries.indexForId(id);
    }
    // [性能] 对主词表 _words 且 target 带稳定 id 时走 O(1) 索引；
    // sameEntryAs 在双方 id>0 时即为 id 相等判断，故按 id 命中与其语义一致。
    if (identical(entries, _words)) {
      final targetId = target.id;
      if (targetId != null && targetId > 0) {
        final hit = _ensureWordsIdIndex()[targetId];
        if (hit != null) {
          return hit;
        }
      }
    }
    for (var i = 0; i < entries.length; i += 1) {
      if (_isSameWordEntry(entries[i], target)) {
        return i;
      }
    }
    return -1;
  }

  bool _isSameWordEntry(WordEntry a, WordEntry b) {
    return a.sameEntryAs(b);
  }

  Wordbook? _resolveWordbookForEntry(WordEntry entry) {
    return _wordbooks
            .where((item) => item.id == entry.wordbookId)
            .cast<Wordbook?>()
            .firstOrNull ??
        (_selectedWordbook?.id == entry.wordbookId ? _selectedWordbook : null);
  }

  void _persistPlaybackProgressNow() {
    _settings.savePlaybackProgressByWordbook(
      _playbackStore.playbackProgressByWordbookPath,
    );
  }

  void _schedulePlaybackProgressPersist() {
    if (_disposed) return;
    _playbackProgressPersistPending = true;
    _playbackProgressPersistTimer?.cancel();
    _playbackProgressPersistTimer = Timer(
      AppState._playbackProgressPersistDebounce,
      _flushPlaybackProgressPersist,
    );
  }

  void _flushPlaybackProgressPersist() {
    _playbackProgressPersistTimer?.cancel();
    _playbackProgressPersistTimer = null;
    if (!_playbackProgressPersistPending) {
      return;
    }
    try {
      _persistPlaybackProgressNow();
      _playbackProgressPersistPending = false;
    } catch (error, stackTrace) {
      _log.e(
        'app_state',
        'playback progress persist failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (!_disposed) {
        _schedulePlaybackProgressPersist();
      }
    }
  }

  void _rememberPlaybackProgressImpl(
    WordEntry? entry, {
    bool immediate = false,
  }) {
    final resolvedEntry = entry ?? currentWord;
    if (resolvedEntry == null) {
      return;
    }
    final wordbook = _resolveWordbookForEntry(resolvedEntry);
    final path = wordbook?.path.trim() ?? '';
    if (path.isEmpty) {
      return;
    }
    final previous = _playbackStore.playbackProgressByWordbookPath[path];
    if (previous != null &&
        previous.wordId == resolvedEntry.id &&
        previous.entryUid == resolvedEntry.entryUid &&
        previous.primaryGloss == resolvedEntry.primaryGloss &&
        previous.word == resolvedEntry.word) {
      return;
    }
    _playbackStore.playbackProgressByWordbookPath =
        <String, PlaybackProgressSnapshot>{
          ..._playbackStore.playbackProgressByWordbookPath,
          path: PlaybackProgressSnapshot(
            wordbookPath: path,
            wordId: resolvedEntry.id,
            entryUid: resolvedEntry.entryUid,
            primaryGloss: resolvedEntry.primaryGloss,
            word: resolvedEntry.word,
            updatedAt: DateTime.now(),
          ),
        };
    if (immediate) {
      _playbackProgressPersistTimer?.cancel();
      _playbackProgressPersistTimer = null;
      _playbackProgressPersistPending = false;
      _persistPlaybackProgressNow();
    } else {
      _schedulePlaybackProgressPersist();
    }
  }

  void _persistPracticeDashboard({bool immediate = true}) {
    if (_practiceSubmissionBarrier != null) {
      _practiceDashboardPersistPending = true;
      return;
    }
    if (immediate || _disposed) {
      _practiceDashboardPersistTimer?.cancel();
      _practiceDashboardPersistTimer = null;
      _practiceDashboardPersistPending = false;
      try {
        _persistPracticeDashboardNow();
      } catch (_) {
        _practiceDashboardPersistPending = true;
        if (!_disposed) _persistPracticeDashboard(immediate: false);
        rethrow;
      }
      return;
    }
    _practiceDashboardPersistPending = true;
    _practiceDashboardPersistTimer?.cancel();
    _practiceDashboardPersistTimer = Timer(
      AppState._practiceDashboardPersistDebounce,
      _flushPracticeDashboardPersist,
    );
  }

  void _flushPracticeDashboardPersist() {
    _practiceDashboardPersistTimer?.cancel();
    _practiceDashboardPersistTimer = null;
    if (!_practiceDashboardPersistPending) {
      return;
    }
    try {
      _persistPracticeDashboardNow();
      _practiceDashboardPersistPending = false;
    } catch (error, stackTrace) {
      _log.e(
        'practice',
        'practice dashboard persist failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (!_disposed) {
        _practiceDashboardPersistTimer = Timer(
          AppState._practiceDashboardPersistDebounce,
          _flushPracticeDashboardPersist,
        );
      }
    }
  }

  PracticeDashboardState _practiceDashboardSnapshot({
    bool includeTrackedEntries = true,
  }) {
    final trackedEntries = !includeTrackedEntries
        ? const <PracticeTrackedEntrySnapshot>[]
        : _practiceStore.trackedEntriesByWord.values
              .map(PracticeTrackedEntrySnapshot.fromWordEntry)
              .toList(growable: false);
    return PracticeDashboardState(
      date: _practiceStore.dateKey,
      todaySessions: _practiceStore.todaySessions,
      todayReviewed: _practiceStore.todayReviewed,
      todayRemembered: _practiceStore.todayRemembered,
      totalSessions: _practiceStore.totalSessions,
      totalReviewed: _practiceStore.totalReviewed,
      totalRemembered: _practiceStore.totalRemembered,
      lastSessionTitle: _practiceStore.lastSessionTitle,
      rememberedWords: _practiceStore.rememberedWords,
      weakWords: _practiceStore.weakWords,
      weakReasonIdsByWord: _practiceStore.weakWordReasons,
      history: _practiceStore.sessionHistory,
      sessionPrefs: PracticeSessionPreferences(
        autoAddWeakWordsToTask: _practiceStore.autoAddWeakWordsToTask,
        autoPlayPronunciation: _practiceStore.autoPlayPronunciation,
        showHintsByDefault: _practiceStore.showHintsByDefault,
        showAnswerFeedbackDialog: _practiceStore.showAnswerFeedbackDialog,
        defaultQuestionType: _practiceStore.defaultQuestionType,
      ),
      roundSettings: _practiceStore.roundSettings,
      launchCursors: _practiceStore.launchCursors,
      trackedEntries: trackedEntries,
    );
  }

  void _persistPracticeDashboardNow() {
    if (_practiceSubmissionBarrier != null) {
      _practiceDashboardPersistPending = true;
      return;
    }
    final repository = _practiceRepository;
    if (_supportsAtomicPracticePersistence) {
      _persistAtomicPracticeBatch(repository as AtomicPracticePersistence);
      return;
    }
    final watch = Stopwatch()..start();
    final snapshot = _practiceDashboardSnapshot();
    final trackedEntries = snapshot.trackedEntries;
    _settings.savePracticeDashboard(snapshot);
    if (watch.elapsedMilliseconds >= _practiceDashboardPersistWarnThresholdMs) {
      _log.w(
        'practice',
        'practice dashboard persist slow',
        data: <String, Object?>{
          'elapsedMs': watch.elapsedMilliseconds,
          'trackedEntries': trackedEntries.length,
          'history': _practiceStore.sessionHistory.length,
          'rememberedWords': _practiceStore.rememberedWords.length,
          'weakWords': _practiceStore.weakWords.length,
        },
      );
    }
  }

  void _queuePracticeMemoryProgress(WordMemoryProgress progress) {
    _pendingPracticeProgressByWordId[progress.wordId] = progress;
    _schedulePracticeAnswerPersistence();
  }

  void _queuePracticeMemoryEvent({
    required int wordId,
    required String eventKind,
    required int quality,
    required List<String> weakReasonIds,
    required String sessionTitle,
    DateTime? createdAt,
  }) {
    _pendingPracticeMemoryEvents.add(
      _PendingPracticeMemoryEvent(
        wordId: wordId,
        eventKind: eventKind,
        quality: quality,
        weakReasonIds: List<String>.from(weakReasonIds, growable: false),
        sessionTitle: sessionTitle,
        createdAt: createdAt ?? DateTime.now(),
      ),
    );
    _schedulePracticeAnswerPersistence();
  }

  void _schedulePracticeAnswerPersistence() {
    if (_disposed) return;
    _practiceAnswerPersistTimer?.cancel();
    _practiceAnswerPersistTimer = Timer(
      AppState._practiceAnswerPersistDebounce,
      _flushPracticeAnswerPersistence,
    );
  }

  void _flushPracticeAnswerPersistence() {
    if (_practiceSubmissionBarrier != null) return;
    _practiceAnswerPersistTimer?.cancel();
    _practiceAnswerPersistTimer = null;
    if (_pendingPracticeProgressByWordId.isEmpty &&
        _pendingPracticeMemoryEvents.isEmpty) {
      return;
    }

    final watch = Stopwatch()..start();
    final progressUpdates = _pendingPracticeProgressByWordId.values.toList(
      growable: false,
    )..sort((left, right) => left.wordId.compareTo(right.wordId));
    var persistedProgressUpdates = 0;
    var persistedEvents = 0;

    try {
      final repository = _practiceRepository;
      if (_supportsAtomicPracticePersistence) {
        _persistAtomicPracticeBatch(repository as AtomicPracticePersistence);
        return;
      }
      for (final progress in progressUpdates) {
        _practiceRepository.upsertWordMemoryProgress(progress);
        if (identical(
          _pendingPracticeProgressByWordId[progress.wordId],
          progress,
        )) {
          _pendingPracticeProgressByWordId.remove(progress.wordId);
        }
        persistedProgressUpdates += 1;
      }
      while (_pendingPracticeMemoryEvents.isNotEmpty) {
        final event = _pendingPracticeMemoryEvents.first;
        _practiceRepository.insertWordMemoryEvent(
          wordId: event.wordId,
          eventKind: event.eventKind,
          quality: event.quality,
          weakReasonIds: event.weakReasonIds,
          sessionTitle: event.sessionTitle,
          createdAt: event.createdAt,
        );
        _pendingPracticeMemoryEvents.removeFirst();
        persistedEvents += 1;
      }
    } catch (error, stackTrace) {
      _log.e(
        'practice',
        'practice answer persistence flush failed',
        error: error,
        stackTrace: stackTrace,
        data: <String, Object?>{
          'persistedProgressUpdates': persistedProgressUpdates,
          'remainingProgressUpdates': _pendingPracticeProgressByWordId.length,
          'persistedEvents': persistedEvents,
          'remainingEvents': _pendingPracticeMemoryEvents.length,
        },
      );
      if (!_disposed) {
        _schedulePracticeAnswerPersistence();
      }
      return;
    }
    if (watch.elapsedMilliseconds >= _practiceAnswerWriteWarnThresholdMs) {
      _log.w(
        'practice',
        'practice answer persistence flush slow',
        data: <String, Object?>{
          'elapsedMs': watch.elapsedMilliseconds,
          'progressUpdates': persistedProgressUpdates,
          'events': persistedEvents,
        },
      );
    }
  }

  void _flushDeferredPersistence() {
    _flushPlaybackProgressPersist();
    _flushPracticeAnswerPersistence();
    _flushPracticeDashboardPersist();
  }

  int _playbackProgressIndexForWordbook(Wordbook wordbook) {
    final snapshot =
        _playbackStore.playbackProgressByWordbookPath[wordbook.path.trim()];
    if (snapshot == null) {
      return -1;
    }
    final scoped = _scopeWords;
    final entries = _searchQuery.trim().isEmpty ? _words : scoped;
    if (entries.isEmpty) {
      return -1;
    }
    final byId = snapshot.wordId;
    if (byId != null) {
      final index = entries.indexWhere((item) => item.id == byId);
      if (index >= 0) {
        return index;
      }
    }
    final entryUid = snapshot.entryUid?.trim() ?? '';
    if (entryUid.isNotEmpty) {
      final index = entries.indexWhere((item) => item.entryUid == entryUid);
      if (index >= 0) {
        return index;
      }
    }
    final primaryGloss = snapshot.primaryGloss?.trim() ?? '';
    if (primaryGloss.isNotEmpty) {
      final index = entries.indexWhere(
        (item) =>
            item.word == snapshot.word &&
            (item.primaryGloss?.trim() ?? item.summaryMeaningText.trim()) ==
                primaryGloss,
      );
      if (index >= 0) {
        return index;
      }
    }
    return entries.indexWhere((item) => item.word == snapshot.word);
  }

  bool _restorePlaybackProgressForSelectedWordbookImpl() {
    if (_playbackStore.isPlaying) {
      return false;
    }
    final selectedWordbook = _selectedWordbook;
    if (selectedWordbook == null || _words.isEmpty) {
      return false;
    }
    final index = _playbackProgressIndexForWordbook(selectedWordbook);
    if (index < 0) {
      return false;
    }
    final target = (_searchQuery.trim().isEmpty ? _words : _scopeWords)[index];
    final current = currentWord;
    if (current != null && _isSameWordEntry(current, target)) {
      return false;
    }
    _setCurrentWordByEntry(target);
    resetTestModeProgress();
    _notifyStateChanged();
    return true;
  }

  bool _shouldEagerLoadWordbookOnStartup(Wordbook wordbook) {
    return wordbook.wordCount <= _startupEagerWordLoadLimit;
  }

  bool _shouldUseLiteWordQueries(Wordbook wordbook) {
    return wordbook.wordCount > _startupEagerWordLoadLimit;
  }

  Future<void> _reloadPersistentStateAfterDatabaseChange() async {
    // Invalidate any in-flight isolate query before replacing the database
    // snapshot. Its result must never repopulate state from the old database.
    _wordbookLoadGeneration += 1;
    _wordbookLoadBusyGeneration = null;
    _pendingSelectedWordbookLoad = null;
    _clearMemoryProgressIndex();
    _config = _settings.loadPlayConfig();
    _playback.updateRuntimeConfig(_config);

    final languageSetting = _settings.loadUiLanguage();
    if (languageSetting == SettingsService.uiLanguageSystem) {
      _uiLanguageFollowsSystem = true;
      _uiLanguage = _resolveSystemUiLanguage();
    } else {
      _uiLanguageFollowsSystem = false;
      _uiLanguage = AppI18n.normalizeLanguageCode(languageSetting);
    }
    _startupStore.syncPersistentStateFromSettings();
    _weatherStore.syncEnabledFromSettings();
    _toolboxLayoutState = _settings.loadToolboxLayoutState().normalizedFor(
      ModuleIds.toolboxModules,
    );
    _bottomNavigationAutoHideEnabled = _settings
        .loadBottomNavigationAutoHideEnabled();
    _rememberedWords = _settings.loadRememberedWords();
    _playbackStore.playbackProgressByWordbookPath = _settings
        .loadPlaybackProgressByWordbook();

    _testModeStore.syncFromSettings();

    // The backing database has changed; resolve the goal from the new snapshot.
    _learningGoal = null;
    _learningGoalLoaded = false;

    _practiceStore.dateKey = '';
    _practiceStore.todaySessions = 0;
    _practiceStore.todayReviewed = 0;
    _practiceStore.todayRemembered = 0;
    _practiceStore.totalSessions = 0;
    _practiceStore.totalReviewed = 0;
    _practiceStore.totalRemembered = 0;
    _practiceStore.lastSessionTitle = '';
    _practiceStore.rememberedWords = <String>[];
    _practiceStore.weakWords = <String>[];
    _practiceStore.weakWordReasons = <String, List<String>>{};
    _practiceStore.sessionHistory = <PracticeSessionRecord>[];
    _practiceStore.launchCursors = <String, int>{};
    _practiceStore.autoAddWeakWordsToTask = false;
    _practiceStore.autoPlayPronunciation = false;
    _practiceStore.showHintsByDefault = false;
    _practiceStore.showAnswerFeedbackDialog = true;
    _practiceStore.defaultQuestionType = PracticeQuestionType.flashcard;
    _practiceStore.roundSettings = PracticeRoundSettings.defaults;

    _searchQuery = '';
    _searchMode = SearchMode.all;
    _wordbookSearchStore.cancel();
    _invalidateVisibleWordsCache();
    _loadPracticeDashboard();
    _ensurePracticeDate(persist: true);
    await _loadSleepAssistantDataImpl();
    await _focusService.init();
    await _reloadWordbooks(keepCurrentSelection: false);
    await _syncSpecialWordbooks();
    if (_disposed) return;
    _refreshLocalizedWordbookNames();
    if (_weatherStore.enabled) {
      unawaited(refreshWeather(force: true));
    }
  }

  void _setMessage(
    String key, {
    Map<String, Object?> params = const <String, Object?>{},
  }) {
    _message = key;
    _messageParams = params;
    _log.w(
      'app_state',
      'message set',
      data: <String, Object?>{'key': key, 'params': params.toString()},
    );
  }

  void _setBusy(
    bool value, {
    String? messageKey,
    Map<String, Object?> params = const <String, Object?>{},
    String? detail,
    double? progress,
  }) {
    _busy = value;
    if (value) {
      _busyMessageKey = messageKey;
      _busyMessageParams = params;
      final trimmedDetail = detail?.trim() ?? '';
      _busyDetail = trimmedDetail.isEmpty ? null : trimmedDetail;
      _busyProgress = progress?.clamp(0.0, 1.0).toDouble();
    } else {
      _busyMessageKey = null;
      _busyMessageParams = const <String, Object?>{};
      _busyDetail = null;
      _busyProgress = null;
    }
    _notifyStateChanged();
  }

  double? _busyProgressForWordbookLoad(BuiltInWordbookLoadProgress progress) {
    final stageProgress = progress.progress;
    if (stageProgress == null) {
      return progress.stage == BuiltInWordbookLoadStage.completed ? 1.0 : null;
    }
    return switch (progress.stage) {
      BuiltInWordbookLoadStage.downloading => (stageProgress * 0.72).clamp(
        0.0,
        0.72,
      ),
      BuiltInWordbookLoadStage.processing =>
        (0.72 + stageProgress * 0.26).clamp(0.72, 0.98),
      BuiltInWordbookLoadStage.completed => 1.0,
    };
  }

  String _busyDetailForWordbookLoadProgress(
    BuiltInWordbookLoadProgress progress,
  ) {
    final i18n = AppI18n(_uiLanguage);
    return switch (progress.stage) {
      BuiltInWordbookLoadStage.downloading => _busyDownloadDetailText(
        i18n,
        receivedBytes: progress.receivedBytes ?? 0,
        totalBytes: progress.totalBytes ?? 0,
        progress: progress.progress,
      ),
      BuiltInWordbookLoadStage.processing => _busyProcessingDetailText(
        i18n,
        processedEntries: progress.processedEntries ?? 0,
        totalEntries: progress.totalEntries,
        progress: progress.progress,
      ),
      BuiltInWordbookLoadStage.completed => _busyProcessingDetailText(
        i18n,
        processedEntries:
            progress.processedEntries ?? progress.totalEntries ?? 0,
        totalEntries: progress.totalEntries ?? progress.processedEntries,
        progress: 1.0,
      ),
    };
  }

  String _busyDownloadDetailText(
    AppI18n i18n, {
    required int receivedBytes,
    required int totalBytes,
    required double? progress,
  }) {
    final label = i18n.t('download');
    if (totalBytes <= 0) {
      return label;
    }
    final percent = (((progress ?? 0) * 100).clamp(0.0, 100.0)).round();
    return '$label ${_formatByteSize(receivedBytes)}/${_formatByteSize(totalBytes)} | $percent%';
  }

  String _busyProcessingDetailText(
    AppI18n i18n, {
    required int processedEntries,
    required int? totalEntries,
    required double? progress,
  }) {
    final label = i18n.t('processing');
    if (totalEntries == null || totalEntries <= 0) {
      return processedEntries <= 0 ? label : '$label | $processedEntries';
    }
    final percent = (((progress ?? 0) * 100).clamp(0.0, 100.0)).round();
    return '$label | $processedEntries/$totalEntries | $percent%';
  }

  String _formatByteSize(int bytes) {
    if (bytes <= 0) {
      return '0 B';
    }
    const units = <String>['B', 'KB', 'MB', 'GB'];
    var size = bytes.toDouble();
    var unitIndex = 0;
    while (size >= 1024 && unitIndex < units.length - 1) {
      size /= 1024;
      unitIndex += 1;
    }
    final precision = size >= 100 || unitIndex == 0 ? 0 : 1;
    return '${size.toStringAsFixed(precision)} ${units[unitIndex]}';
  }

  void _onWeatherStoreChanged() {
    _notifyStateChanged();
  }

  void _onTestModeStoreChanged() {
    _notifyStateChanged();
  }

  void _onStartupStoreChanged() {
    _notifyStateChanged();
  }

  void _notifyStateChanged() {
    if (_disposed) {
      return;
    }
    notifyListeners();
  }

  void _notifyPlaybackChanged() {
    if (_disposed) {
      return;
    }
    _playbackStore.notifyChanged();
  }

  void _notifyPracticeChanged() {
    if (_disposed) {
      return;
    }
    _practiceStore.notifyChanged();
  }

  /// Refresh practice surfaces after a session route is closed. Answer writes
  /// remain local to the session and do not rebuild the hidden tab per word.
  void refreshPracticeViews() => _notifyPracticeChanged();

  bool get isDisposed => _disposed;

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _sleepRoutineController.dispose();
    _sleepSoundController.dispose();
    _sleepSupportSessionController.dispose();
    _wordbookLoadGeneration += 1;
    _wordbookLoadBusyGeneration = null;
    _pendingSelectedWordbookLoad = null;
    _wordbookSearchStore.cancel();
    _flushDeferredPersistence();
    _ambientSyncGeneration += 1;
    _ambientSyncDebounceTimer?.cancel();
    _playbackProgressPersistTimer?.cancel();
    _playbackProgressPersistTimer = null;
    _practiceDashboardPersistTimer?.cancel();
    _practiceDashboardPersistTimer = null;
    _practiceAnswerPersistTimer?.cancel();
    _practiceAnswerPersistTimer = null;
    _playbackStore.playSessionId += 1;
    _playbackStore.wordbookPlaybackSyncToken += 1;
    _clearPlaybackSession(notify: false);
    _weatherStore.removeListener(_onWeatherStoreChanged);
    _testModeStore.removeListener(_onTestModeStoreChanged);
    _startupStore.removeListener(_onStartupStoreChanged);
    if (_ownsWeatherStore) {
      _weatherStore.dispose();
    }
    if (_ownsTestModeStore) {
      _testModeStore.dispose();
    }
    if (_ownsStartupStore) {
      _startupStore.dispose();
    }
    WidgetsBinding.instance.removeObserver(this);
    unawaited(
      _playback.dispose().catchError((Object error, StackTrace stackTrace) {
        _log.e(
          'app_state',
          'playback dispose failed',
          error: error,
          stackTrace: stackTrace,
        );
      }),
    );
    _focusService.dispose();
    unawaited(
      _ambient.stopAll().catchError((Object error, StackTrace stackTrace) {
        _log.e(
          'app_state',
          'ambient dispose stop failed',
          error: error,
          stackTrace: stackTrace,
        );
      }),
    );
    unawaited(
      _asr.dispose().catchError((Object error, StackTrace stackTrace) {
        _log.e(
          'app_state',
          'asr dispose failed',
          error: error,
          stackTrace: stackTrace,
        );
      }),
    );
    _playbackStore.dispose();
    _practiceStore.dispose();
    _wordbookImportStore.dispose();
    _wordbookLoadStore.dispose();
    _onlineAmbientCatalogService.dispose();
    if (_practiceSubmissionBarrier != null || _practiceWriter != null) {
      unawaited(
        closePracticePersistence()
            .then((_) {
              _maintenanceRepository.dispose();
            })
            .catchError((Object error, StackTrace stack) {
              _log.e(
                'practice',
                'practice writer close failed',
                error: error,
                stackTrace: stack,
              );
            }),
      );
    } else {
      _maintenanceRepository.dispose();
    }
    super.dispose();
  }
}

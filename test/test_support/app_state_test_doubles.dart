import 'package:vocabulary_sleep_app/src/models/play_config.dart';
import 'package:vocabulary_sleep_app/src/models/todo_item.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/ambient_service.dart';
import 'package:vocabulary_sleep_app/src/services/asr_service.dart';
import 'package:vocabulary_sleep_app/src/services/focus_service.dart';
import 'package:vocabulary_sleep_app/src/services/playback_service.dart';
import 'package:vocabulary_sleep_app/src/services/system_calendar_service.dart';
import 'package:vocabulary_sleep_app/src/services/todo_reminder_service.dart';

class TrackingPlaybackService implements PlaybackService {
  @override
  bool get isPaused => false;

  @override
  bool get isPlaying => false;

  @override
  bool get isPrepared => _prepared;

  int updateCalls = 0;
  int playWordsCalls = 0;
  int prepareCalls = 0;
  int startPreparedCalls = 0;
  int speakTextCalls = 0;
  PlayConfig? lastConfig;
  PlayConfig? lastSpeakTextConfig;
  String? lastSpeakText;
  bool? lastSpeakTextRequiredLocalLanguage;
  Object? speakTextError;
  final List<PlayConfig> speakTextConfigs = <PlayConfig>[];
  final List<String> speakTextTexts = <String>[];
  List<Object?> speakTextErrors = <Object?>[];
  final List<({int current, int total, PlayUnit unit})> unitChangesToEmit =
      <({int current, int total, PlayUnit unit})>[];
  bool _prepared = false;

  @override
  void updateRuntimeConfig(PlayConfig config) {
    updateCalls += 1;
    lastConfig = config;
  }

  @override
  Future<List<String>> getLocalVoices() async => const <String>[];

  @override
  Future<int> getApiTtsCacheSizeBytes() async => 0;

  @override
  Future<void> clearApiTtsCache() async {}

  @override
  Future<void> playWords({
    required List<WordEntry> words,
    required int startIndex,
    required PlayConfig config,
    WordResolveCallback? resolveWord,
    WordChangeCallback? onWordChanged,
    UnitChangeCallback? onUnitChanged,
    void Function()? onFinished,
  }) async {
    playWordsCalls += 1;
    _prepared = false;
    for (final change in unitChangesToEmit) {
      onUnitChanged?.call(change.current, change.total, change.unit);
    }
    onFinished?.call();
  }

  @override
  Future<PreparedPlaySession> preparePlay({
    required List<WordEntry> words,
    required int startIndex,
    required PlayConfig config,
    WordResolveCallback? resolveWord,
    WordChangeCallback? onWordChanged,
    UnitChangeCallback? onUnitChanged,
    void Function()? onFinished,
  }) async {
    prepareCalls += 1;
    _prepared = true;
    return PreparedPlaySession(
      words: words,
      startIndex: startIndex,
      config: config,
      resolveWord: resolveWord,
      onWordChanged: onWordChanged,
      onUnitChanged: onUnitChanged,
      onFinished: onFinished,
      indices: const <int>[],
      runId: 0,
    );
  }

  @override
  Future<void> startPreparedPlay() async {
    startPreparedCalls += 1;
    _prepared = false;
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> resume() async {}

  @override
  Future<void> stop() async {
    _prepared = false;
  }

  @override
  Future<void> dispose() async {
    _prepared = false;
  }

  @override
  Future<void> skipCurrentWord() async {}

  @override
  Future<void> speakText(
    String text,
    PlayConfig config, {
    bool requireLocalLanguage = false,
    bool Function()? shouldStartLocal,
  }) async {
    speakTextCalls += 1;
    lastSpeakText = text;
    lastSpeakTextConfig = config;
    lastSpeakTextRequiredLocalLanguage = requireLocalLanguage;
    speakTextTexts.add(text);
    speakTextConfigs.add(config);
    if (speakTextErrors.isNotEmpty) {
      final error = speakTextErrors.removeAt(0);
      if (error != null) {
        throw error;
      }
      return;
    }
    final error = speakTextError;
    if (error != null) {
      throw error;
    }
  }
}

class StubAmbientService implements AmbientService {
  @override
  Future<void> init() async {}

  @override
  List<AmbientSource> get sources => const <AmbientSource>[];

  @override
  bool get isEnabled => true;

  @override
  double get masterVolume => 0;

  @override
  void setEnabled(bool value) {}

  @override
  void setMasterVolume(double value) {}

  @override
  void setSourceEnabled(String sourceId, bool enabled) {}

  @override
  void setSourceVolume(String sourceId, double value) {}

  @override
  void addFileSource(String path, {String? name}) {}

  @override
  void addFileSourceWithMetadata(
    String path, {
    String? id,
    String? name,
    String? categoryKey,
    bool enabled = true,
    double volume = 0.5,
  }) {}

  @override
  void addRemoteSource({
    required String id,
    required String name,
    required String remoteUrl,
    required String categoryKey,
    double volume = 0.5,
  }) {}

  @override
  void removeSource(String sourceId) {}

  @override
  Future<void> stopAll() async {}

  @override
  Future<void> reset() async {}

  @override
  Future<void> syncPlayback() async {}
}

class StubAsrService implements AsrServiceContract {
  @override
  Future<String?> startRecording({required AsrProviderType provider}) async {
    return null;
  }

  @override
  Future<String?> stopRecording() async {
    return null;
  }

  @override
  Future<void> cancelRecording() async {}

  @override
  void stopOfflineRecognition() {}

  @override
  Future<AsrResult> transcribeFile({
    required String audioPath,
    required AsrConfig config,
    String? expectedText,
    TtsConfig? ttsConfig,
    AsrProgressCallback? onProgress,
  }) async {
    return const AsrResult(success: false, error: 'stubAsrNotConfigured');
  }

  @override
  Future<AsrOfflineModelStatus> getOfflineModelStatus(
    AsrProviderType provider,
  ) async {
    return AsrOfflineModelStatus(
      provider: provider,
      installed: false,
      bytes: 0,
    );
  }

  @override
  Future<void> prepareOfflineModel({
    required AsrProviderType provider,
    required String language,
    AsrProgressCallback? onProgress,
  }) async {}

  @override
  Future<void> removeOfflineModel(AsrProviderType provider) async {}

  @override
  Future<PronScoringPackStatus> getPronScoringPackStatus(
    PronScoringMethod method,
  ) async {
    return PronScoringPackStatus(method: method, installed: false, bytes: 0);
  }

  @override
  Future<void> preparePronScoringPack({
    required PronScoringMethod method,
    AsrProgressCallback? onProgress,
  }) async {}

  @override
  Future<void> removePronScoringPack(PronScoringMethod method) async {}

  @override
  Future<void> dispose() async {}
}

class _StubSystemCalendarService implements SystemCalendarService {
  @override
  Future<void> syncTodo(TodoItem item) async {}

  @override
  Future<void> removeTodoReminder(int todoId) async {}

  @override
  Future<void> dispose() async {}
}

class _StubTodoReminderService implements TodoReminderService {
  @override
  Future<TodoReminderCapability> getCapability() async {
    return const TodoReminderCapability(
      notificationsGranted: true,
      notificationPermissionRequestable: false,
      exactAlarmGranted: true,
      exactAlarmSettingsAvailable: false,
    );
  }

  @override
  Future<bool> requestNotificationPermission() async => true;

  @override
  Future<void> openExactAlarmSettings() async {}

  @override
  Future<void> syncTodo(TodoItem item) async {}

  @override
  Future<void> removeTodoReminder(int todoId) async {}

  @override
  Future<int?> consumePendingTodoLaunchId() async => null;

  @override
  Future<TodoReminderLaunchAction?> consumePendingTodoAction() async => null;

  @override
  Future<void> dispose() async {}
}

class StubFocusService extends FocusService {
  StubFocusService(
    super.database, {
    super.settings,
    this.todos = const <TodoItem>[],
  }) : super(
         ambient: null,
         systemCalendar: _StubSystemCalendarService(),
         todoReminder: _StubTodoReminderService(),
         tts: null,
       );

  final List<TodoItem> todos;
  int initCalls = 0;

  @override
  Future<void> init() async {
    initCalls += 1;
  }

  @override
  List<TodoItem> getTodos() => todos;

  @override
  Future<int?> consumePendingTodoReminderLaunchId() async => null;
}

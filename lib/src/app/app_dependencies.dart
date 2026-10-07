import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Override;
import 'package:provider/provider.dart';

import '../repositories/repositories.dart';
import '../services/ambient_service.dart';
import '../services/ai/ai_assistant_gateway.dart';
import '../services/ai/ai_assistant_service.dart';
import '../services/ai/local_template_ai_provider.dart';
import '../services/ai/openai_compatible_provider.dart';
import '../services/asr_service.dart';
import '../services/built_in_wordbook_source.dart';
import '../services/cstcloud_resource_cache_service.dart';
import '../services/cstcloud_resource_prewarm_service.dart';
import '../services/database_service.dart';
import '../services/focus_service.dart';
import '../services/playback_service.dart';
import '../services/reminder_service.dart';
import '../services/secure_key_value_store.dart';
import '../services/settings_service.dart';
import '../services/system_calendar_service.dart';
import '../services/todo_reminder_service.dart';
import '../services/tts_service.dart';
import '../services/wordbook_import_service.dart';
import '../state/app_state.dart';
import '../state/app_state_provider.dart';

/// Centralizes long-lived services so app startup wiring stays in one place.
class AppDependencies {
  AppDependencies._({
    required this.database,
    required this.maintenanceRepository,
    required this.settingsStoreRepository,
    required this.wordbookRepository,
    required this.practiceRepository,
    required this.ambientRepository,
    required this.focusRepository,
    required this.sleepRepository,
    required this.cstCloudResourceCache,
    required this.cstCloudResourcePrewarm,
    required this.settings,
    required this.playback,
    required this.ambient,
    required this.asr,
    required this.focusService,
    required this.appState,
    required this.aiAssistantGateway,
  });

  final AppDatabaseService database;
  final MaintenanceRepository maintenanceRepository;
  final SettingsStoreRepository settingsStoreRepository;
  final WordbookRepository wordbookRepository;
  final PracticeRepository practiceRepository;
  final AmbientRepository ambientRepository;
  final FocusRepository focusRepository;
  final SleepRepository sleepRepository;
  final CstCloudResourceCacheService cstCloudResourceCache;
  final CstCloudResourcePrewarmService cstCloudResourcePrewarm;
  final SettingsService settings;
  final PlaybackService playback;
  final AmbientService ambient;
  final AsrServiceContract asr;
  final FocusService focusService;
  final AppState appState;
  final AiAssistantGateway aiAssistantGateway;

  factory AppDependencies.create() {
    final importer = WordbookImportService();
    final cstCloudResourceCache = CstCloudResourceCacheService();
    final cstCloudResourcePrewarm = CstCloudResourcePrewarmService(
      cstCloudResourceCache,
    );
    final database = AppDatabaseService(
      importer,
      builtInWordbookSource: CstCloudBuiltInWordbookSource(
        cstCloudResourceCache,
        fallback: const AssetBuiltInWordbookSource(),
      ),
    );
    final settingsStoreRepository = DatabaseSettingsStoreRepository(database);
    final maintenanceRepository = DatabaseMaintenanceRepository(database);
    final settings = SettingsService.fromRepository(settingsStoreRepository);
    final wordbookRepository = DatabaseWordbookRepository(database);
    final practiceRepository = DatabasePracticeRepository(database);
    final ambientRepository = DatabaseAmbientRepository(database);
    final focusRepository = DatabaseFocusRepository(database);
    final sleepRepository = SettingsStoreSleepRepository(
      settingsStoreRepository,
    );
    final tts = TtsService();
    final playback = PlaybackService(tts);
    final ambient = AmbientService(resourceCache: cstCloudResourceCache);
    final asr = AsrService();
    final reminder = PlatformReminderService();
    final todoReminder = PlatformTodoReminderService();
    final systemCalendar = PlatformSystemCalendarService(database);
    final focusService = FocusService.fromRepository(
      repository: focusRepository,
      settings: settings,
      ambient: ambient,
      reminder: reminder,
      systemCalendar: systemCalendar,
      todoReminder: todoReminder,
      tts: tts,
    );
    final appState = AppState(
      database: database,
      settings: settings,
      playback: playback,
      ambient: ambient,
      asr: asr,
      focusService: focusService,
      maintenanceRepository: maintenanceRepository,
      wordbookRepository: wordbookRepository,
      practiceRepository: practiceRepository,
      ambientRepository: ambientRepository,
      sleepRepository: sleepRepository,
      remoteResourcePrewarm: cstCloudResourcePrewarm,
    );

    // [风险] AI 辅助 DI 接线（PLAN_471）：OpenAI primary + 本地模板
    // fallback。enabled reader 读 settings KV（默认 false），key reader 委托
    // secure storage slot（惰性读取不缓存明文）。endpoint/model 用常量占位 +
    // settings 读取预留，设置页切片再暴露编辑。不在启动时调用
    // refreshAvailability()，可用性在首次 complete 时惰性判断——用户不开启
    // 即等于无 AI。
    final secureKeyValueStore = FlutterSecureKeyValueStore();
    final aiProvider = OpenAiCompatibleProvider(
      endpoint: _defaultAiEndpoint,
      model: _defaultAiModel,
      enabledReader: () async => settings.loadAiAssistantEnabled(),
      apiKeyReader: () => secureKeyValueStore.read(aiAssistantApiKeySlot),
    );
    final aiAssistantGateway = AiAssistantService(
      primaryProvider: aiProvider,
      fallbackProvider: const LocalTemplateAiProvider(),
    );

    return AppDependencies._(
      database: database,
      maintenanceRepository: maintenanceRepository,
      settingsStoreRepository: settingsStoreRepository,
      wordbookRepository: wordbookRepository,
      practiceRepository: practiceRepository,
      ambientRepository: ambientRepository,
      focusRepository: focusRepository,
      sleepRepository: sleepRepository,
      cstCloudResourceCache: cstCloudResourceCache,
      cstCloudResourcePrewarm: cstCloudResourcePrewarm,
      settings: settings,
      playback: playback,
      ambient: ambient,
      asr: asr,
      focusService: focusService,
      appState: appState,
      aiAssistantGateway: aiAssistantGateway,
    );
  }

  /// AI 辅助 secure storage slot（PLAN_471）。key 本身只存于系统安全存储，
  /// 不落 settings 行/备份/导出。
  static const String aiAssistantApiKeySlot = 'ai_assistant.api_key.v1';

  // endpoint/model 占位常量：设置页切片再暴露编辑（届时读 settings）。
  static const String _defaultAiEndpoint =
      'https://api.openai.com/v1/chat/completions';
  static const String _defaultAiModel = 'gpt-4o-mini';

  List<Override> get riverpodOverrides => <Override>[
    appStateProvider.overrideWith((ref) => appState),
    cstCloudResourceCacheProvider.overrideWithValue(cstCloudResourceCache),
  ];

  Widget wrapWithProviders(Widget child) {
    return MultiProvider(
      providers: [
        Provider<CstCloudResourceCacheService>.value(
          value: cstCloudResourceCache,
        ),
        ChangeNotifierProvider<AppState>.value(value: appState),
      ],
      child: child,
    );
  }
}

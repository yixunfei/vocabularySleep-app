import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:vocabulary_sleep_app/src/core/module_system/module_system.dart';
import 'package:vocabulary_sleep_app/src/models/app_home_tab.dart';
import 'package:vocabulary_sleep_app/src/models/focus_startup_tab.dart';
import 'package:vocabulary_sleep_app/src/models/play_config.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/weather_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/models/wordbook.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_repository.dart';
import 'package:vocabulary_sleep_app/src/repositories/settings_store_repository.dart';
import 'package:vocabulary_sleep_app/src/repositories/wordbook_repository.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/playback_service.dart';
import 'package:vocabulary_sleep_app/src/services/weather_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_query_worker.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/wordbook_import_store.dart';
import 'package:vocabulary_sleep_app/src/state/wordbook_load_store.dart';
import 'test_support/app_state_test_doubles.dart';

class _MemoryDatabaseService extends AppDatabaseService {
  _MemoryDatabaseService({
    this.wordbooks = const <Wordbook>[],
    Map<int, List<WordEntry>>? wordsByWordbookId,
  }) : _wordsByWordbookId = wordsByWordbookId ?? <int, List<WordEntry>>{},
       super(WordbookImportService());

  final List<Wordbook> wordbooks;
  final Map<int, List<WordEntry>> _wordsByWordbookId;
  final Map<String, String> _settings = <String, String>{};
  bool _seeded = false;
  int initCalls = 0;
  int memoryProgressQueryCalls = 0;

  Map<String, String> get settingsValues => _settings;

  // Settings live in this adapter's map, outside the native SQLite transaction.
  @override
  bool get supportsAtomicPracticePersistence => false;

  @override
  Future<void> init() async {
    initCalls += 1;
    await super.init();
    if (_seeded) {
      return;
    }
    _seeded = true;
    await _seedWordbooks();
  }

  Future<void> _seedWordbooks() async {
    final existingByPath = <String, Wordbook>{
      for (final item in AppDatabaseServiceWordbookQuery(this).getWordbooks())
        item.path: item,
    };

    for (final expected in wordbooks) {
      final words = _wordsByWordbookId[expected.id] ?? const <WordEntry>[];
      if (expected.path == 'builtin:favorites' ||
          expected.path == 'builtin:task') {
        final existing = existingByPath[expected.path];
        if (existing == null) {
          continue;
        }
        clearWordbook(existing.id);
        for (final entry in words) {
          upsertWord(existing.id, entry.toPayload());
        }
        continue;
      }

      await importWordbook(
        sourcePath: expected.path,
        name: expected.name,
        entries: words.map((item) => item.toPayload()).toList(growable: false),
      );
    }

    if (wordbooks.isEmpty) {
      return;
    }
    final sqlite = sqlite3.open(dbPath);
    try {
      for (final expected in wordbooks) {
        sqlite.execute(
          'UPDATE wordbooks SET name = ?, word_count = ? WHERE path = ?',
          <Object?>[expected.name, expected.wordCount, expected.path],
        );
      }
    } finally {
      sqlite.dispose();
    }
  }

  String? getSetting(String key) => _settings[key];

  void setSetting(String key, String value) {
    _settings[key] = value;
  }

  List<Wordbook> getWordbooks() => List<Wordbook>.from(wordbooks);

  List<WordEntry> getWords(
    int wordbookId, {
    int limit = 100000,
    int offset = 0,
  }) {
    final words = _wordsByWordbookId[wordbookId] ?? const <WordEntry>[];
    return words.skip(offset).take(limit).toList(growable: false);
  }

  List<WordEntry> getWordsLite(
    int wordbookId, {
    int limit = 100000,
    int offset = 0,
  }) {
    return getWords(wordbookId, limit: limit, offset: offset)
        .map(
          (entry) => entry.copyWith(
            fields: const <WordFieldItem>[],
            rawContent: entry.summaryMeaningText,
          ),
        )
        .toList(growable: false);
  }

  WordEntry? hydrateWordEntry(WordEntry entry) {
    final words = _wordsByWordbookId[entry.wordbookId] ?? const <WordEntry>[];
    for (final candidate in words) {
      if (candidate.sameEntryAs(entry)) {
        return candidate;
      }
    }
    return null;
  }

  Map<int, WordMemoryProgress> getWordMemoryProgressByWordIds(
    Iterable<int> wordIds,
  ) {
    memoryProgressQueryCalls += 1;
    return const <int, WordMemoryProgress>{};
  }

  List<DownloadedAmbientSoundInfo> getDownloadedAmbientSounds() {
    return const <DownloadedAmbientSoundInfo>[];
  }

  List<String> getWordTexts(
    int wordbookId, {
    int limit = 100000,
    int offset = 0,
  }) {
    final words = _wordsByWordbookId[wordbookId] ?? const <WordEntry>[];
    return words
        .skip(offset)
        .take(limit)
        .map((item) => item.word)
        .toList(growable: false);
  }
}

class _CountingPracticeRepository implements PracticeRepository {
  _CountingPracticeRepository(this._database);

  final AppDatabaseService _database;
  int progressQueryCalls = 0;

  @override
  Map<int, WordMemoryProgress> getWordMemoryProgressByWordIds(
    Iterable<int> wordIds,
  ) {
    progressQueryCalls += 1;
    return _database.getWordMemoryProgressByWordIds(wordIds);
  }

  @override
  void upsertWordMemoryProgress(WordMemoryProgress progress) {
    _database.upsertWordMemoryProgress(progress);
  }

  @override
  void insertWordMemoryEvent({
    required int wordId,
    required String eventKind,
    required int quality,
    List<String> weakReasonIds = const <String>[],
    String? sessionTitle,
    DateTime? createdAt,
  }) {
    _database.insertWordMemoryEvent(
      wordId: wordId,
      eventKind: eventKind,
      quality: quality,
      weakReasonIds: weakReasonIds,
      sessionTitle: sessionTitle,
      createdAt: createdAt,
    );
  }

  @override
  Future<String> writeTextExport({
    required String contents,
    required String defaultFileStem,
    required String extension,
    String? directoryPath,
    String? fileName,
  }) {
    return _database.writeTextExport(
      contents: contents,
      defaultFileStem: defaultFileStem,
      extension: extension,
      directoryPath: directoryPath,
      fileName: fileName,
    );
  }
}

class _CountingWordbookRepository extends DatabaseWordbookRepository {
  _CountingWordbookRepository(super.database);

  int liteQueryCalls = 0;
  int searchLiteQueryCalls = 0;

  @override
  List<WordEntry> getWordsLite(
    int wordbookId, {
    int limit = 100000,
    int offset = 0,
  }) {
    liteQueryCalls += 1;
    return super.getWordsLite(wordbookId, limit: limit, offset: offset);
  }

  @override
  Future<List<WordEntry>> getWordsLiteAsync(
    int wordbookId, {
    int limit = 100000,
    int offset = 0,
  }) {
    return Future<List<WordEntry>>.value(
      getWordsLite(wordbookId, limit: limit, offset: offset),
    );
  }

  @override
  List<WordEntry> searchWordsLite(
    int wordbookId, {
    required String query,
    required String mode,
    int limit = 100000,
    int offset = 0,
  }) {
    searchLiteQueryCalls += 1;
    return super.searchWordsLite(
      wordbookId,
      query: query,
      mode: mode,
      limit: limit,
      offset: offset,
    );
  }

  @override
  Future<WordbookSearchResult> searchWordsLiteAsync(
    int wordbookId, {
    required String query,
    required String mode,
    int limit = 100000,
  }) async {
    final entries = searchWordsLite(
      wordbookId,
      query: query,
      mode: mode,
      limit: limit,
    );
    return WordbookSearchResult(entries: entries, totalCount: entries.length);
  }
}

class _ProgressWordbookRepository extends DatabaseWordbookRepository {
  _ProgressWordbookRepository(super.database);

  @override
  Future<int> importWordbookFileAsync({
    required String filePath,
    required String name,
    void Function(int processedEntries, int? totalEntries)? onProgress,
  }) async {
    for (var processed = 0; processed <= 100; processed += 1) {
      onProgress?.call(processed, 100);
    }
    return 100;
  }
}

class _LazyProgressWordbookRepository extends DatabaseWordbookRepository {
  _LazyProgressWordbookRepository(super.database);

  bool progressEnabled = false;

  @override
  bool isLazyBuiltInPath(String path) =>
      progressEnabled && path == 'dict:builtin:large';

  @override
  Future<int> ensureBuiltInWordbookLoaded(
    String path, {
    BuiltInWordbookLoadProgressCallback? onProgress,
  }) async {
    for (var processed = 0; processed <= 100; processed += 1) {
      onProgress?.call(
        BuiltInWordbookLoadProgress(
          stage: BuiltInWordbookLoadStage.processing,
          progress: processed / 100,
          processedEntries: processed,
          totalEntries: 100,
        ),
      );
    }
    return 1;
  }
}

class _ControllableLazyWordbookRepository extends DatabaseWordbookRepository {
  _ControllableLazyWordbookRepository(super.database);

  final Completer<void> started = Completer<void>();
  final Completer<void> release = Completer<void>();

  @override
  bool isLazyBuiltInPath(String path) => path == 'dict:builtin:large';

  @override
  Future<int> ensureBuiltInWordbookLoaded(
    String path, {
    BuiltInWordbookLoadProgressCallback? onProgress,
  }) async {
    onProgress?.call(
      const BuiltInWordbookLoadProgress(
        stage: BuiltInWordbookLoadStage.downloading,
        progress: 0.1,
        processedEntries: 1,
        totalEntries: 10,
      ),
    );
    if (!started.isCompleted) {
      started.complete();
    }
    await release.future;
    onProgress?.call(
      const BuiltInWordbookLoadProgress(
        stage: BuiltInWordbookLoadStage.completed,
        progress: 1,
        processedEntries: 10,
        totalEntries: 10,
      ),
    );
    return 10;
  }
}

class _ResolvingPlaybackService extends TrackingPlaybackService {
  List<WordEntry>? lastWords;

  @override
  Future<void> playWords({
    required List<WordEntry> words,
    required int startIndex,
    required PlayConfig config,
    WordResolveCallback? resolveWord,
    UnitChangeCallback? onUnitChanged,
    WordChangeCallback? onWordChanged,
    void Function()? onFinished,
  }) async {
    lastWords = words;
    playWordsCalls += 1;
    for (var index = 0; index < words.length; index += 1) {
      final resolved = resolveWord == null
          ? words[index]
          : await resolveWord(index, words[index]);
      onWordChanged?.call(index, resolved);
    }
    onFinished?.call();
  }
}

class _MapSettingsStoreRepository implements SettingsStoreRepository {
  const _MapSettingsStoreRepository(this._values);

  final Map<String, String> _values;

  @override
  String? getSetting(String key) => _values[key];

  @override
  void setSetting(String key, String value) {
    _values[key] = value;
  }
}

class _FakeWeatherService extends WeatherService {
  int fetchCount = 0;

  @override
  Future<WeatherSnapshot> fetchCurrentWeather() async {
    fetchCount += 1;
    return WeatherSnapshot(
      city: 'Init City $fetchCount',
      countryCode: 'CN',
      temperatureCelsius: 20,
      apparentTemperatureCelsius: 19,
      windSpeedKph: 2,
      weatherCode: 1,
      isDay: true,
      fetchedAt: DateTime.now(),
      forecastDays: <WeatherForecastDay>[
        WeatherForecastDay(
          date: DateTime.now(),
          weatherCode: 1,
          maxTemperatureCelsius: 23,
          minTemperatureCelsius: 15,
        ),
      ],
    );
  }
}

WordEntry _word(int id, String word) {
  return WordEntry(
    id: id,
    wordbookId: 3,
    word: word,
    fields: const <WordFieldItem>[],
  );
}

String _dateKey(DateTime value) {
  final month = value.month.toString().padLeft(2, '0');
  final day = value.day.toString().padLeft(2, '0');
  return '${value.year}-$month-$day';
}

SettingsService _settingsFor(AppDatabaseService database) {
  if (database is _MemoryDatabaseService) {
    return SettingsService.fromRepository(
      _MapSettingsStoreRepository(database.settingsValues),
    );
  }
  return SettingsService(database);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('app_state_init_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
          return tempDir.path;
        });
    AppLogService.instance.resetForTest();
  });

  tearDown(() async {
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'init restores startup settings and selects the primary wordbook',
    () async {
      final database = _MemoryDatabaseService(
        wordbooks: <Wordbook>[
          Wordbook(
            id: 1,
            name: 'Task',
            path: 'builtin:task',
            wordCount: 1,
            createdAt: DateTime(2026, 3, 16),
          ),
          Wordbook(
            id: 2,
            name: 'Favorites',
            path: 'builtin:favorites',
            wordCount: 1,
            createdAt: DateTime(2026, 3, 16),
          ),
          Wordbook(
            id: 3,
            name: 'Core',
            path: 'custom:core',
            wordCount: 2,
            createdAt: DateTime(2026, 3, 16),
          ),
        ],
        wordsByWordbookId: <int, List<WordEntry>>{
          1: <WordEntry>[_word(11, 'Plan')],
          2: <WordEntry>[_word(12, 'Star')],
          3: <WordEntry>[_word(1, 'Alpha'), _word(2, 'Beta')],
        },
      );
      addTearDown(database.dispose);
      final settings = _settingsFor(database);
      final playback = TrackingPlaybackService();
      final focus = StubFocusService(database, settings: settings);
      final weather = _FakeWeatherService();

      settings.saveStartupPage(AppHomeTab.focus);
      settings.saveFocusStartupTab(FocusStartupTab.timer);
      settings.saveWeatherEnabled(true);
      settings.saveStartupTodoPromptEnabled(true);
      settings.saveStartupTodoPromptSuppressedDate(_dateKey(DateTime.now()));
      settings.saveRememberedWords(<String>{'Alpha'});
      settings.saveBottomNavigationAutoHideEnabled(true);
      settings.saveTestModeState(
        const TestModeState(enabled: true, revealed: true, hintRevealed: false),
      );

      final state = AppState(
        database: database,
        settings: settings,
        playback: playback,
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: focus,
        weatherService: weather,
      );

      expect(state.bottomNavigationAutoHideEnabled, isFalse);

      await state.init();
      await pumpEventQueue();

      expect(database.initCalls, 1);
      expect(focus.initCalls, 1);
      expect(playback.updateCalls, 1);
      expect(playback.lastConfig, isNotNull);
      expect(state.initialized, isTrue);
      expect(state.startupPage, AppHomeTab.focus);
      expect(state.focusStartupTab, FocusStartupTab.timer);
      expect(state.weatherEnabled, isTrue);
      expect(state.startupTodoPromptEnabled, isTrue);
      expect(state.shouldShowStartupTodoPromptToday, isFalse);
      expect(state.bottomNavigationAutoHideEnabled, isTrue);
      expect(state.testModeEnabled, isTrue);
      expect(state.testModeRevealed, isTrue);
      expect(state.testModeHintRevealed, isFalse);
      expect(state.selectedWordbook?.path, 'custom:core');
      expect(
        state.words.map((item) => item.word).toList(growable: false),
        <String>['Alpha', 'Beta'],
      );
      expect(state.currentWord?.word, 'Alpha');
      expect(state.favorites, <String>{'word:Star'});
      expect(state.taskWords, <String>{'word:Plan'});
      expect(
        state.recentRememberedWordEntries
            .map((item) => item.word)
            .toList(growable: false),
        <String>['Alpha'],
      );
      expect(weather.fetchCount, 1);
      expect(state.weatherSnapshot?.city, 'Init City 1');
    },
  );

  test(
    'init skips sleep assistant preload when module is disabled, then lazy-loads after re-enable',
    () async {
      final database = _MemoryDatabaseService();
      addTearDown(database.dispose);
      final settings = _settingsFor(database);
      settings.saveModuleToggleState(
        ModuleToggleState.defaults.copyWithModule(
          ModuleIds.toolboxSleepAssistant,
          false,
        ),
      );

      final state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
      );

      await state.init();

      expect(state.isModuleEnabled(ModuleIds.toolboxSleepAssistant), isFalse);
      expect(state.sleepRoutineTemplates, isEmpty);

      state.setModuleEnabled(ModuleIds.toolboxSleepAssistant, true);
      await pumpEventQueue();

      expect(state.isModuleEnabled(ModuleIds.toolboxSleepAssistant), isTrue);
      expect(state.sleepRoutineTemplates, isNotEmpty);
    },
  );

  test('disabling sleep assistant stops running sleep routine', () async {
    final database = _MemoryDatabaseService();
    addTearDown(database.dispose);
    final settings = _settingsFor(database);
    final state = AppState(
      database: database,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
    );

    await state.init();
    state.startSleepRoutine();
    expect(state.sleepRoutineRunnerState.isRunning, isTrue);

    state.setModuleEnabled(ModuleIds.toolboxSleepAssistant, false);

    expect(state.isModuleEnabled(ModuleIds.toolboxSleepAssistant), isFalse);
    expect(state.sleepRoutineRunnerState.isRunning, isFalse);
  });

  test('resetUserData auto-initializes database before reset flow', () async {
    final database = AppDatabaseService(WordbookImportService());
    final settings = _settingsFor(database);
    final state = AppState(
      database: database,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
    );
    addTearDown(database.dispose);

    final success = await state.resetUserData();

    expect(success, isTrue);
    expect(state.error, isNull);
    expect(state.lastBackupPath, isNotNull);
    expect(await File(state.lastBackupPath!).exists(), isTrue);
    expect(
      database.getWordbooks().map((item) => item.path).toSet(),
      containsAll(<String>{'builtin:favorites', 'builtin:task'}),
    );
  });

  test(
    'init restores last playback progress for the selected wordbook',
    () async {
      final database = AppDatabaseService(WordbookImportService());
      await database.init();
      addTearDown(database.dispose);

      await database.importWordbook(
        sourcePath: 'custom:test_playback_progress_restore',
        name: 'Playback restore test',
        entries: const <WordEntryPayload>[
          WordEntryPayload(
            word: 'Alpha',
            fields: <WordFieldItem>[
              WordFieldItem(key: 'meaning', label: 'Meaning', value: 'First'),
            ],
            rawContent: 'First',
          ),
          WordEntryPayload(
            word: 'Bravo',
            fields: <WordFieldItem>[
              WordFieldItem(key: 'meaning', label: 'Meaning', value: 'Second'),
            ],
            rawContent: 'Second',
          ),
        ],
      );

      final initialSettings = _settingsFor(database);
      final initialState = AppState(
        database: database,
        settings: initialSettings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: initialSettings),
      );
      await initialState.init();
      await initialState.selectWordEntry(initialState.words.last);
      initialState.rememberPlaybackProgress(initialState.words.last);

      final restoredSettings = _settingsFor(database);
      final restoredState = AppState(
        database: database,
        settings: restoredSettings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: restoredSettings),
      );

      await restoredState.init();

      expect(
        restoredState.selectedWordbook?.path,
        'custom:test_playback_progress_restore',
      );
      expect(restoredState.currentWord?.word, 'Bravo');
    },
  );

  test(
    'init restores playback progress by standard identity when headwords repeat',
    () async {
      final database = AppDatabaseService(WordbookImportService());
      await database.init();
      addTearDown(database.dispose);

      await database.importWordbook(
        sourcePath: 'custom:test_playback_progress_standard_identity',
        name: 'Playback identity restore test',
        entries: const <WordEntryPayload>[
          WordEntryPayload(
            word: 'set',
            fields: <WordFieldItem>[
              WordFieldItem(key: 'meaning', label: 'Meaning', value: '放置'),
            ],
            rawContent: '放置',
            entryUid: 'set-put',
            primaryGloss: '放置',
            schemaVersion: 'wordbook.v1',
          ),
          WordEntryPayload(
            word: 'set',
            fields: <WordFieldItem>[
              WordFieldItem(key: 'meaning', label: 'Meaning', value: '集合'),
            ],
            rawContent: '集合',
            entryUid: 'set-collection',
            primaryGloss: '集合',
            schemaVersion: 'wordbook.v1',
          ),
        ],
      );

      final initialSettings = _settingsFor(database);
      final initialState = AppState(
        database: database,
        settings: initialSettings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: initialSettings),
      );
      await initialState.init();
      final targetEntry = initialState.words.last;
      await initialState.selectWordEntry(targetEntry);
      initialState.rememberPlaybackProgress(targetEntry);

      final restoredSettings = _settingsFor(database);
      final restoredState = AppState(
        database: database,
        settings: restoredSettings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: restoredSettings),
      );

      await restoredState.init();

      expect(restoredState.words, hasLength(2));
      expect(restoredState.currentWord?.entryUid, 'set-collection');
      expect(restoredState.currentWord?.primaryGloss, '集合');
    },
  );

  test(
    'selectWordEntry hydrates full fields for deferred large wordbooks',
    () async {
      final database = AppDatabaseService(WordbookImportService());
      await database.init();
      addTearDown(database.dispose);

      await database.importWordbook(
        sourcePath: 'custom:test_large_wordbook_hydration',
        name: 'Large hydration test',
        entries: const <WordEntryPayload>[
          WordEntryPayload(
            word: 'a',
            fields: <WordFieldItem>[
              WordFieldItem(
                key: 'meaning',
                label: 'Meaning',
                value: '不定冠词，用于可数单数名词前',
              ),
              WordFieldItem(
                key: 'meanings_zh',
                label: 'Chinese meanings',
                value: <String>['不定冠词，用于可数单数名词前', '英文字母表中的第一个字母'],
              ),
              WordFieldItem(
                key: 'parts_of_speech',
                label: 'Parts of speech',
                value: <Map<String, Object?>>[
                  <String, Object?>{
                    'pos': 'article',
                    'zh': <String>['不定冠词，用于可数单数名词前'],
                  },
                ],
              ),
              WordFieldItem(
                key: 'pronunciations',
                label: 'Pronunciations',
                value: <Map<String, Object?>>[
                  <String, Object?>{
                    'ipa': '/eɪ/',
                    'tags': <String>['US'],
                  },
                ],
              ),
              WordFieldItem(
                key: 'frequency_rank',
                label: 'Frequency rank',
                value: 5,
              ),
            ],
            rawContent: '不定冠词，用于可数单数名词前',
            entryUid: 'large-book-a',
            primaryGloss: '不定冠词，用于可数单数名词前',
            schemaVersion: 'wordbook.v1',
          ),
        ],
      );

      final wordbook = database.getWordbooks().firstWhere(
        (item) => item.path == 'custom:test_large_wordbook_hydration',
      );
      final sqlite = sqlite3.open(database.dbPath);
      addTearDown(sqlite.dispose);
      sqlite.execute(
        'UPDATE wordbooks SET word_count = 2000 WHERE id = ?',
        <Object?>[wordbook.id],
      );

      final settings = _settingsFor(database);
      final state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
      );
      await state.init();

      final largeWordbook = state.wordbooks.firstWhere(
        (item) => item.path == 'custom:test_large_wordbook_hydration',
      );
      await state.selectWordbook(largeWordbook);

      expect(state.selectedWordbookLoaded, isFalse);
      final lite = state.getVisibleWordsPage(limit: 1).single;
      expect(
        lite.fields.map((field) => field.key).toList(growable: false),
        <String>['meaning'],
      );

      await state.selectWordEntry(lite);

      final current = state.currentWord;
      expect(current, isNotNull);
      expect(
        current!.fields.map((field) => field.key).toList(growable: false),
        containsAll(<String>[
          'meaning',
          'meanings_zh',
          'parts_of_speech',
          'pronunciations',
          'frequency_rank',
        ]),
      );
    },
  );

  test(
    'init resets stale practice day counters but keeps totals and cursors',
    () async {
      final database = _MemoryDatabaseService();
      addTearDown(database.dispose);
      final settings = _settingsFor(database);
      final yesterday = DateTime.now().subtract(const Duration(days: 1));

      settings.savePracticeDashboard(
        PracticeDashboardState(
          date: _dateKey(yesterday),
          todaySessions: 3,
          todayReviewed: 12,
          todayRemembered: 8,
          totalSessions: 7,
          totalReviewed: 28,
          totalRemembered: 19,
          lastSessionTitle: 'Yesterday sprint',
          rememberedWords: const <String>['Alpha'],
          weakWords: const <String>['Beta'],
          launchCursors: const <String, int>{'practice:warmup': 2},
          trackedEntries: const <PracticeTrackedEntrySnapshot>[
            PracticeTrackedEntrySnapshot(
              id: 2,
              wordbookId: 1,
              word: 'Beta',
              meaning: 'Second letter',
              rawContent: '',
            ),
          ],
        ),
      );

      final state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
      );

      await state.init();

      expect(state.practiceTodaySessions, 0);
      expect(state.practiceTodayReviewed, 0);
      expect(state.practiceTodayRemembered, 0);
      expect(state.practiceTotalSessions, 7);
      expect(state.practiceTotalReviewed, 28);
      expect(state.practiceTotalRemembered, 19);
      expect(state.practiceLastSessionTitle, 'Yesterday sprint');
      expect(state.practiceRememberedWords, <String>['Alpha']);
      expect(state.practiceWeakWords, <String>['Beta']);
      expect(
        state.practiceWrongNotebookEntries
            .map((item) => item.word)
            .toList(growable: false),
        <String>['Beta'],
      );

      final restoredDashboard = settings.loadPracticeDashboard();
      expect(restoredDashboard.date, _dateKey(DateTime.now()));
      expect(restoredDashboard.todaySessions, 0);
      expect(restoredDashboard.todayReviewed, 0);
      expect(restoredDashboard.todayRemembered, 0);
      expect(
        restoredDashboard.launchCursors,
        containsPair('practice:warmup', 2),
      );
      expect(restoredDashboard.trackedEntries, hasLength(1));
    },
  );

  test(
    'deferred library pages reuse the first page across repeated reads',
    () async {
      final database = _MemoryDatabaseService(
        wordbooks: <Wordbook>[
          Wordbook(
            id: 21,
            name: 'Large page cache',
            path: 'custom:large_page_cache',
            wordCount: 2000,
            createdAt: DateTime(2026, 4, 13),
          ),
        ],
        wordsByWordbookId: <int, List<WordEntry>>{
          21: <WordEntry>[
            _word(2101, 'Alpha').copyWith(wordbookId: 21, meaning: 'first'),
            _word(2102, 'Beta').copyWith(wordbookId: 21, meaning: 'second'),
          ],
        },
      );
      addTearDown(database.dispose);
      final settings = _settingsFor(database);
      final repository = _CountingWordbookRepository(database);
      final state = AppState(
        database: database,
        settings: settings,
        wordbookRepository: repository,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
      );
      addTearDown(state.dispose);

      await state.init();
      final largeWordbook = state.wordbooks.firstWhere(
        (item) => item.path == 'custom:large_page_cache',
      );
      await state.selectWordbook(largeWordbook);
      repository.liteQueryCalls = 0;

      final firstPage = state.getVisibleWordsPage(limit: 20);
      expect(firstPage, hasLength(2));
      expect(repository.liteQueryCalls, 1);

      final repeatedPage = state.getVisibleWordsPage(limit: 20);
      expect(repeatedPage, hasLength(2));
      expect(
        repeatedPage.map((item) => item.word),
        firstPage.map((item) => item.word),
      );
      expect(repository.liteQueryCalls, 1);

      repository.searchLiteQueryCalls = 0;
      await state.setSearchQuery('Beta');
      final searchedPage = state.getVisibleWordsPage(limit: 20);
      expect(searchedPage.map((item) => item.word), <String>['Beta']);
      expect(repository.searchLiteQueryCalls, 1);
      expect(
        state.getVisibleWordsPage(limit: 20).map((item) => item.word),
        <String>['Beta'],
      );
      expect(repository.searchLiteQueryCalls, 1);
    },
  );

  test(
    'playback hydration keeps the lite word list and memory cache intact',
    () async {
      final entries = <WordEntry>[
        WordEntry(
          id: 401,
          wordbookId: 4,
          word: 'Alpha',
          fields: const <WordFieldItem>[
            WordFieldItem(key: 'meaning', label: 'Meaning', value: 'first'),
            WordFieldItem(key: 'detail', label: 'Detail', value: '完整释义'),
          ],
        ),
        WordEntry(
          id: 402,
          wordbookId: 4,
          word: 'Beta',
          fields: const <WordFieldItem>[
            WordFieldItem(key: 'meaning', label: 'Meaning', value: 'second'),
            WordFieldItem(key: 'detail', label: 'Detail', value: '完整释义二'),
          ],
        ),
      ];
      final database = _MemoryDatabaseService(
        wordbooks: <Wordbook>[
          Wordbook(
            id: 4,
            name: 'Large',
            path: 'custom:large_hydration',
            wordCount: 2500,
            createdAt: DateTime(2026, 4, 13),
          ),
        ],
        wordsByWordbookId: <int, List<WordEntry>>{4: entries},
      );
      addTearDown(database.dispose);
      final settings = _settingsFor(database);
      final playback = _ResolvingPlaybackService();
      final state = AppState(
        database: database,
        settings: settings,
        playback: playback,
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
      );

      await state.init();
      await state.loadSelectedWordbook();
      final loadedWords = state.words;
      final loadedVersion = state.wordsVersion;
      final memoryQueriesAfterLoad = database.memoryProgressQueryCalls;

      await state.play();

      // Playback owns a stable snapshot; hydration must not replace the UI window.
      expect(
        playback.lastWords!.map((entry) => entry.id),
        loadedWords.map((entry) => entry.id),
      );
      expect(
        playback.lastWords!.map((entry) => entry.word),
        loadedWords.map((entry) => entry.word),
      );
      expect(identical(state.words, loadedWords), isTrue);
      expect(state.wordsVersion, loadedVersion);
      expect(database.memoryProgressQueryCalls, memoryQueriesAfterLoad);
      expect(
        state.currentWord?.fields.map((item) => item.key),
        contains('detail'),
      );
    },
  );

  test(
    'playCurrentWordbook loads deferred large wordbook and plays on first tap',
    () async {
      final database = _MemoryDatabaseService(
        wordbooks: <Wordbook>[
          Wordbook(
            id: 3,
            name: 'Core',
            path: 'custom:core',
            wordCount: 2,
            createdAt: DateTime(2026, 4, 13),
          ),
          Wordbook(
            id: 4,
            name: 'Large',
            path: 'custom:large',
            wordCount: 2500,
            createdAt: DateTime(2026, 4, 13),
          ),
        ],
        wordsByWordbookId: <int, List<WordEntry>>{
          3: <WordEntry>[_word(1, 'Alpha'), _word(2, 'Beta')],
          4: <WordEntry>[
            _word(41, 'Gamma').copyWith(wordbookId: 4, meaning: 'third'),
            _word(42, 'Delta').copyWith(wordbookId: 4, meaning: 'fourth'),
          ],
        },
      );
      addTearDown(database.dispose);
      final settings = _settingsFor(database);
      final playback = TrackingPlaybackService();
      final state = AppState(
        database: database,
        settings: settings,
        playback: playback,
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
      );

      await state.init();

      final largeWordbook = state.wordbooks.firstWhere(
        (item) => item.path == 'custom:large',
      );
      await state.selectWordbook(largeWordbook);

      expect(state.selectedWordbook?.path, 'custom:large');
      expect(state.selectedWordbookRequiresOnDemandLoad, isTrue);
      expect(state.selectedWordbookLoaded, isFalse);
      expect(state.currentWord, isNull);
      expect(state.words, isEmpty);

      await state.playCurrentWordbook();

      expect(playback.playWordsCalls, 1);
      expect(state.selectedWordbookLoaded, isTrue);
      expect(state.selectedWordbookRequiresOnDemandLoad, isFalse);
      expect(state.currentWord?.word, 'Gamma');
      expect(
        state.words.map((item) => item.word).toList(growable: false),
        <String>['Gamma', 'Delta'],
      );
    },
  );

  test(
    'memory progress index reuses loaded ids across wordbook switches',
    () async {
      final database = _MemoryDatabaseService(
        wordbooks: <Wordbook>[
          Wordbook(
            id: 11,
            name: 'First',
            path: 'custom:first',
            wordCount: 2,
            createdAt: DateTime(2026, 4, 13),
          ),
          Wordbook(
            id: 12,
            name: 'Second',
            path: 'custom:second',
            wordCount: 2,
            createdAt: DateTime(2026, 4, 13),
          ),
        ],
        wordsByWordbookId: <int, List<WordEntry>>{
          11: <WordEntry>[
            _word(1101, 'Alpha').copyWith(wordbookId: 11),
            _word(1102, 'Bravo').copyWith(wordbookId: 11),
          ],
          12: <WordEntry>[
            _word(1201, 'Charlie').copyWith(wordbookId: 12),
            _word(1202, 'Delta').copyWith(wordbookId: 12),
          ],
        },
      );
      addTearDown(database.dispose);
      final settings = _settingsFor(database);
      final practiceRepository = _CountingPracticeRepository(database);
      final state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
        practiceRepository: practiceRepository,
      );
      addTearDown(state.dispose);

      await state.init();
      final initiallySelected = state.selectedWordbook!;
      final otherBook = state.wordbooks.firstWhere(
        (book) =>
            book.path.startsWith('custom:') && book.id != initiallySelected.id,
      );
      final queriesAfterFirstLoad = practiceRepository.progressQueryCalls;

      await state.selectWordbook(otherBook);
      final queriesAfterSecondLoad = practiceRepository.progressQueryCalls;
      expect(queriesAfterSecondLoad, queriesAfterFirstLoad + 1);

      await state.selectWordbook(initiallySelected);
      expect(practiceRepository.progressQueryCalls, queriesAfterSecondLoad);
    },
  );

  test(
    'playback changes use the dedicated revision without global notifications',
    () async {
      final database = _MemoryDatabaseService(
        wordbooks: <Wordbook>[
          Wordbook(
            id: 3,
            name: 'Core',
            path: 'custom:core',
            wordCount: 2,
            createdAt: DateTime(2026, 4, 13),
          ),
        ],
        wordsByWordbookId: <int, List<WordEntry>>{
          3: <WordEntry>[_word(1, 'Alpha'), _word(2, 'Beta')],
        },
      );
      addTearDown(database.dispose);
      final settings = _settingsFor(database);
      final playback = TrackingPlaybackService()
        ..unitChangesToEmit.addAll(
          const <({int current, int total, PlayUnit unit})>[
            (current: 1, total: 3, unit: PlayUnit(type: 'word', text: 'Alpha')),
            (
              current: 2,
              total: 3,
              unit: PlayUnit(type: 'meaning', text: 'first'),
            ),
            (
              current: 3,
              total: 3,
              unit: PlayUnit(type: 'spelling', text: 'A-l-p-h-a'),
            ),
          ],
        );
      final state = AppState(
        database: database,
        settings: settings,
        playback: playback,
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
      );

      await state.init();

      var globalNotifications = 0;
      var unitNotifications = 0;
      var playbackNotifications = 0;
      state.addListener(() => globalNotifications += 1);
      state.playbackUnitProgressListenable.addListener(
        () => unitNotifications += 1,
      );
      state.playbackRevisionListenable.addListener(
        () => playbackNotifications += 1,
      );

      await state.playCurrentWordbook();

      expect(playback.playWordsCalls, 1);
      expect(unitNotifications, 4);
      expect(globalNotifications, 0);
      expect(playbackNotifications, greaterThanOrEqualTo(2));
    },
  );

  test(
    'wordbook import progress stays off the global notification channel',
    () async {
      final database = _MemoryDatabaseService();
      final settings = _settingsFor(database);
      final state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
        wordbookRepository: _ProgressWordbookRepository(database),
      );
      addTearDown(state.dispose);
      await state.init();

      var globalNotifications = 0;
      var importNotifications = 0;
      final snapshots = <WordbookImportProgressSnapshot>[];
      state.addListener(() => globalNotifications += 1);
      state.wordbookImportListenable.addListener(() {
        importNotifications += 1;
        snapshots.add(state.wordbookImportListenable.value);
      });

      await state.importWordbookFile('ignored.json', 'Large import');

      expect(importNotifications, greaterThanOrEqualTo(102));
      expect(
        snapshots.any(
          (snapshot) => snapshot.active && snapshot.processedEntries == 50,
        ),
        isTrue,
      );
      expect(globalNotifications, lessThan(10));
      expect(state.wordbookImportActive, isFalse);
    },
  );

  test(
    'lazy wordbook load progress stays off the global notification channel',
    () async {
      const lazyWordbook = Wordbook(
        id: 41,
        name: 'Large built-in',
        path: 'dict:builtin:large',
        wordCount: 0,
        createdAt: null,
      );
      final database = _MemoryDatabaseService(
        wordbooks: const <Wordbook>[lazyWordbook],
      );
      final settings = _settingsFor(database);
      final repository = _LazyProgressWordbookRepository(database);
      final state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
        wordbookRepository: repository,
      );
      addTearDown(state.dispose);
      await state.init();
      repository.progressEnabled = true;

      var globalNotifications = 0;
      var loadNotifications = 0;
      final snapshots = <WordbookLoadProgressSnapshot>[];
      state.addListener(() => globalNotifications += 1);
      state.wordbookLoadListenable.addListener(() {
        loadNotifications += 1;
        snapshots.add(state.wordbookLoadListenable.value);
      });

      await state.selectWordbook(lazyWordbook);

      expect(loadNotifications, greaterThanOrEqualTo(102));
      expect(
        snapshots.any(
          (snapshot) => snapshot.active && (snapshot.progress ?? 0) > 0.8,
        ),
        isTrue,
      );
      expect(globalNotifications, lessThan(10));
      expect(state.wordbookLoadListenable.value.active, isFalse);
    },
  );

  test('new selection supersedes an in-flight lazy wordbook load', () async {
    const lazyWordbook = Wordbook(
      id: 41,
      name: 'Large built-in',
      path: 'dict:builtin:large',
      wordCount: 0,
      createdAt: null,
    );
    const regularWordbook = Wordbook(
      id: 42,
      name: 'Regular',
      path: 'custom:regular',
      wordCount: 1,
      createdAt: null,
    );
    final database = _MemoryDatabaseService(
      wordbooks: const <Wordbook>[lazyWordbook, regularWordbook],
      wordsByWordbookId: <int, List<WordEntry>>{
        42: <WordEntry>[_word(4201, 'Current')],
      },
    );
    addTearDown(database.dispose);
    final repository = _ControllableLazyWordbookRepository(database);
    final state = AppState(
      database: database,
      settings: _settingsFor(database),
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database),
      wordbookRepository: repository,
    );
    addTearDown(state.dispose);
    await state.init();
    final selectableLazyWordbook = state.wordbooks.firstWhere(
      (item) => item.path == lazyWordbook.path,
    );
    final selectableRegularWordbook = state.wordbooks.firstWhere(
      (item) => item.path == regularWordbook.path,
    );

    final lazyLoad = state.selectWordbook(selectableLazyWordbook);
    await repository.started.future;
    expect(state.wordbookLoadListenable.value.active, isTrue);

    await state.selectWordbook(selectableRegularWordbook);
    expect(state.selectedWordbook?.path, regularWordbook.path);
    expect(state.currentWord?.word, 'Current');
    expect(state.wordbookLoadListenable.value.active, isFalse);
    expect(state.busy, isFalse);

    repository.release.complete();
    await lazyLoad;
    expect(state.selectedWordbook?.path, regularWordbook.path);
    expect(state.currentWord?.word, 'Current');
  });

  test('disposing during a lazy load ignores late progress', () async {
    const lazyWordbook = Wordbook(
      id: 41,
      name: 'Large built-in',
      path: 'dict:builtin:large',
      wordCount: 0,
      createdAt: null,
    );
    final database = _MemoryDatabaseService(
      wordbooks: const <Wordbook>[lazyWordbook],
    );
    addTearDown(database.dispose);
    final repository = _ControllableLazyWordbookRepository(database);
    final state = AppState(
      database: database,
      settings: _settingsFor(database),
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database),
      wordbookRepository: repository,
    );
    await state.init();
    final selectableLazyWordbook = state.wordbooks.firstWhere(
      (item) => item.path == lazyWordbook.path,
    );

    final lazyLoad = state.selectWordbook(selectableLazyWordbook);
    await repository.started.future;
    state.dispose();
    repository.release.complete();

    await expectLater(lazyLoad, completes);
  });
}

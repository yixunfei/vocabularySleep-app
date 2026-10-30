import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';

import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_repository.dart';
import 'package:vocabulary_sleep_app/src/repositories/settings_store_repository.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'test_support/app_state_test_doubles.dart';

class _MemoryDatabaseService extends AppDatabaseService {
  _MemoryDatabaseService() : super(WordbookImportService());

  final Map<String, String> _settings = <String, String>{};
  final Map<int, WordMemoryProgress> _progressByWordId =
      <int, WordMemoryProgress>{};

  String? getSetting(String key) => _settings[key];

  void setSetting(String key, String value) {
    _settings[key] = value;
  }

  Map<int, WordMemoryProgress> getWordMemoryProgressByWordIds(
    Iterable<int> wordIds,
  ) {
    final output = <int, WordMemoryProgress>{};
    for (final wordId in wordIds) {
      final progress = _progressByWordId[wordId];
      if (progress != null) {
        output[wordId] = progress;
      }
    }
    return output;
  }

  void upsertWordMemoryProgress(WordMemoryProgress progress) {
    _progressByWordId[progress.wordId] = progress;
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

class _PracticeMemoryEventRecord {
  const _PracticeMemoryEventRecord({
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
  final String? sessionTitle;
  final DateTime? createdAt;
}

class _MemoryPracticeRepository implements PracticeRepository {
  _MemoryPracticeRepository(this._database);

  final _MemoryDatabaseService _database;
  final List<_PracticeMemoryEventRecord> memoryEvents =
      <_PracticeMemoryEventRecord>[];
  int upsertWordMemoryProgressCalls = 0;
  int insertWordMemoryEventCalls = 0;
  bool throwOnNextProgressUpsert = false;
  bool throwOnNextMemoryEventInsert = false;

  @override
  Map<int, WordMemoryProgress> getWordMemoryProgressByWordIds(
    Iterable<int> wordIds,
  ) {
    final output = <int, WordMemoryProgress>{};
    for (final wordId in wordIds) {
      final progress = _database._progressByWordId[wordId];
      if (progress != null) {
        output[wordId] = progress;
      }
    }
    return output;
  }

  @override
  void upsertWordMemoryProgress(WordMemoryProgress progress) {
    upsertWordMemoryProgressCalls += 1;
    if (throwOnNextProgressUpsert) {
      throwOnNextProgressUpsert = false;
      throw StateError('planned progress write failure');
    }
    _database._progressByWordId[progress.wordId] = progress;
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
    insertWordMemoryEventCalls += 1;
    if (throwOnNextMemoryEventInsert) {
      throwOnNextMemoryEventInsert = false;
      throw StateError('planned memory event failure');
    }
    memoryEvents.add(
      _PracticeMemoryEventRecord(
        wordId: wordId,
        eventKind: eventKind,
        quality: quality,
        weakReasonIds: List<String>.from(weakReasonIds, growable: false),
        sessionTitle: sessionTitle,
        createdAt: createdAt,
      ),
    );
  }

  @override
  Future<String> writeTextExport({
    required String contents,
    required String defaultFileStem,
    required String extension,
    String? directoryPath,
    String? fileName,
  }) async {
    return fileName ?? '$defaultFileStem.$extension';
  }
}

WordEntry _word(String value, {int? id}) {
  return WordEntry(
    id: id,
    wordbookId: 1,
    word: value,
    fields: const <WordFieldItem>[],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  SettingsService settingsFor(_MemoryDatabaseService database) {
    return SettingsService.fromRepository(
      _MapSettingsStoreRepository(database._settings),
    );
  }

  test('memory event retains answer time across deferred flush', () async {
    final database = _MemoryDatabaseService();
    final settings = settingsFor(database);
    final repository = _MemoryPracticeRepository(database);
    final state = AppState(
      database: database,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
      practiceRepository: repository,
    );
    addTearDown(state.dispose);
    state.recordPracticeAnswer(entry: _word('alpha', id: 1), remembered: true);
    final answerTime = state
        .memoryProgressForWordEntry(_word('alpha', id: 1))!
        .lastPlayed;
    await Future<void>.delayed(const Duration(milliseconds: 15));
    state.flushPendingPersistence();
    expect(repository.memoryEvents.single.createdAt, answerTime);
  });

  test('recordPracticeSession keeps practice lists writable-safe', () {
    final database = _MemoryDatabaseService();
    final settings = settingsFor(database);
    final state = AppState(
      database: database,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
      practiceRepository: _MemoryPracticeRepository(database),
    );

    expect(
      () => state.recordPracticeSession(
        title: 'Memory sync',
        total: 2,
        remembered: 1,
        rememberedWords: <String>['alpha'],
        weakWords: <String>['bravo'],
        rememberedEntries: <WordEntry>[_word('alpha')],
        weakEntries: <WordEntry>[_word('bravo')],
      ),
      returnsNormally,
    );

    expect(state.practiceTodaySessions, 1);
    expect(state.practiceTodayReviewed, 2);
    expect(state.practiceTodayRemembered, 1);
    expect(state.practiceRememberedWords, <String>['alpha']);
    expect(state.practiceWeakWords, <String>['bravo']);
  });

  test(
    'recordPracticeAnswer persists weak notebook and counters immediately',
    () {
      final database = _MemoryDatabaseService();
      final settings = settingsFor(database);
      final state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
        practiceRepository: _MemoryPracticeRepository(database),
      );
      final alpha = _word('alpha', id: 1);
      final bravo = _word('bravo', id: 2);

      state.startPracticeSession(title: 'Live session');
      state.recordPracticeAnswer(
        entry: alpha,
        remembered: false,
        weakReasonIds: const <String>['meaning'],
      );
      state.recordPracticeAnswer(entry: bravo, remembered: true);
      state.finishPracticeSession(
        title: 'Live session',
        total: 2,
        remembered: 1,
        weakReasonIdsByWord: const <String, List<String>>{
          'alpha': <String>['meaning'],
        },
      );

      expect(state.practiceTodaySessions, 1);
      expect(state.practiceTodayReviewed, 2);
      expect(state.practiceTodayRemembered, 1);
      expect(
        state.practiceWrongNotebookEntries.map((item) => item.word).toList(),
        <String>['alpha'],
      );
      expect(state.practiceWeakReasonsForWord(alpha), <String>['meaning']);
      expect(state.practiceSessionHistory.first.title, 'Live session');
    },
  );

  test(
    'practice answers stay off the global AppState notification channel',
    () {
      final database = _MemoryDatabaseService();
      final settings = settingsFor(database);
      final state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
        practiceRepository: _MemoryPracticeRepository(database),
      );
      addTearDown(state.dispose);

      var globalNotifications = 0;
      var practiceNotifications = 0;
      state.addListener(() => globalNotifications += 1);
      state.practiceRevisionListenable.addListener(
        () => practiceNotifications += 1,
      );

      state.startPracticeSession(title: 'isolated');
      state.recordPracticeAnswer(
        entry: _word('alpha', id: 1),
        remembered: true,
      );

      expect(globalNotifications, 0);
      expect(practiceNotifications, 0);

      state.finishPracticeSession(title: 'isolated', total: 1, remembered: 1);

      expect(globalNotifications, 0);
      expect(practiceNotifications, 1);
    },
  );

  test('recordPracticeAnswer keeps tracked practice snapshot lightweight', () {
    final database = _MemoryDatabaseService();
    final settings = settingsFor(database);
    final state = AppState(
      database: database,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
      practiceRepository: _MemoryPracticeRepository(database),
    );
    const entry = WordEntry(
      id: 9,
      wordbookId: 1,
      word: 'anchor',
      entryUid: 'anchor-entry',
      primaryGloss: '固定',
      rawContent: '这是一段不该跟着每题答题一起反复落盘的大块原始内容。',
      fields: <WordFieldItem>[
        WordFieldItem(key: 'meaning', label: 'Meaning', value: '固定'),
        WordFieldItem(key: 'example', label: 'Example', value: 'drop anchor'),
      ],
    );

    state.startPracticeSession(title: 'Snapshot');
    state.recordPracticeAnswer(
      entry: entry,
      remembered: false,
      weakReasonIds: const <String>['meaning'],
    );
    state.flushPendingPersistence();

    final dashboard = settings.loadPracticeDashboard();
    expect(dashboard.trackedEntries, hasLength(1));
    expect(dashboard.trackedEntries.first.word, 'anchor');
    expect(dashboard.trackedEntries.first.meaning, '固定');
    expect(dashboard.trackedEntries.first.fields, isEmpty);
    expect(dashboard.trackedEntries.first.rawContent, isEmpty);
  });

  test(
    'recordPracticeAnswer defers progress events and dashboard until flush',
    () {
      final database = _MemoryDatabaseService();
      final settings = settingsFor(database);
      final repository = _MemoryPracticeRepository(database);
      final state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
        practiceRepository: repository,
      );
      final alpha = _word('alpha', id: 1);

      state.startPracticeSession(title: 'Debounce');
      state.recordPracticeAnswer(
        entry: alpha,
        remembered: false,
        weakReasonIds: const <String>['meaning'],
      );
      state.recordPracticeAnswer(entry: alpha, remembered: true);

      expect(state.practiceTodayReviewed, 2);
      expect(settings.loadPracticeDashboard().todayReviewed, 0);
      expect(database.getWordMemoryProgressByWordIds(<int>[1]), isEmpty);
      expect(repository.memoryEvents, isEmpty);

      state.flushPendingPersistence();

      final progress = database.getWordMemoryProgressByWordIds(<int>[1])[1];
      expect(progress, isNotNull);
      expect(progress!.timesPlayed, 2);
      expect(progress.timesCorrect, 1);
      expect(repository.memoryEvents, hasLength(2));
      expect(repository.memoryEvents.first.eventKind, 'weak');
      expect(repository.memoryEvents.first.weakReasonIds, <String>['meaning']);
      expect(repository.memoryEvents.last.eventKind, 'remembered');
      expect(settings.loadPracticeDashboard().todayReviewed, 2);
    },
  );

  test('paused lifecycle flushes pending practice answer persistence', () {
    final database = _MemoryDatabaseService();
    final settings = settingsFor(database);
    final repository = _MemoryPracticeRepository(database);
    final state = AppState(
      database: database,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
      practiceRepository: repository,
    );
    final alpha = _word('alpha', id: 1);

    state.startPracticeSession(title: 'Lifecycle');
    state.recordPracticeAnswer(entry: alpha, remembered: true);
    expect(repository.memoryEvents, isEmpty);

    state.didChangeAppLifecycleState(AppLifecycleState.paused);

    expect(database.getWordMemoryProgressByWordIds(<int>[1]), contains(1));
    expect(repository.memoryEvents, hasLength(1));
    expect(settings.loadPracticeDashboard().todayReviewed, 1);
  });

  test('flushPendingPersistence retries queued practice answer writes', () {
    final database = _MemoryDatabaseService();
    final settings = settingsFor(database);
    final repository = _MemoryPracticeRepository(database)
      ..throwOnNextProgressUpsert = true;
    final state = AppState(
      database: database,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
      practiceRepository: repository,
    );
    final alpha = _word('alpha', id: 1);

    state.startPracticeSession(title: 'Retry');
    state.recordPracticeAnswer(entry: alpha, remembered: true);

    state.flushPendingPersistence();

    expect(repository.upsertWordMemoryProgressCalls, 1);
    expect(database.getWordMemoryProgressByWordIds(<int>[1]), isEmpty);
    expect(repository.memoryEvents, isEmpty);

    state.flushPendingPersistence();

    expect(repository.upsertWordMemoryProgressCalls, 2);
    expect(database.getWordMemoryProgressByWordIds(<int>[1]), contains(1));
    expect(repository.memoryEvents, hasLength(1));
    expect(repository.memoryEvents.single.eventKind, 'remembered');
  });

  test('beginPracticeBatch advances cursor and honors anchor words', () {
    final database = _MemoryDatabaseService();
    final settings = settingsFor(database);
    final state = AppState(
      database: database,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
      practiceRepository: _MemoryPracticeRepository(database),
    );
    final words = <WordEntry>[_word('alpha'), _word('bravo'), _word('charlie')];

    final firstBatch = state.beginPracticeBatch(
      cursorKey: 'practice:warmup',
      sourceWords: words,
      batchSize: 2,
    );
    expect(
      firstBatch.map((item) => item.word).toList(growable: false),
      <String>['alpha', 'bravo'],
    );

    final secondBatch = state.beginPracticeBatch(
      cursorKey: 'practice:warmup',
      sourceWords: words,
      batchSize: 2,
    );
    expect(
      secondBatch.map((item) => item.word).toList(growable: false),
      <String>['charlie', 'alpha'],
    );

    final anchoredBatch = state.beginPracticeBatch(
      cursorKey: 'practice:warmup',
      sourceWords: words,
      batchSize: 1,
      anchorWord: words[1],
    );
    expect(
      anchoredBatch.map((item) => item.word).toList(growable: false),
      <String>['bravo'],
    );

    final nextBatch = state.beginPracticeBatch(
      cursorKey: 'practice:warmup',
      sourceWords: words,
      batchSize: 1,
    );
    expect(nextBatch.map((item) => item.word).toList(growable: false), <String>[
      'charlie',
    ]);

    final dashboard = settings.loadPracticeDashboard();
    expect(dashboard.launchCursors, containsPair('practice:warmup', 0));
  });

  test(
    'beginPracticeBatch can rotate full rounds with custom cursor advance',
    () {
      final database = _MemoryDatabaseService();
      final settings = settingsFor(database);
      final state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
        practiceRepository: _MemoryPracticeRepository(database),
      );
      final words = <WordEntry>[
        _word('alpha'),
        _word('bravo'),
        _word('charlie'),
      ];

      final firstRound = state.beginPracticeBatch(
        cursorKey: 'practice:scope-full',
        sourceWords: words,
        batchSize: words.length,
        cursorAdvance: 1,
      );
      expect(
        firstRound.map((item) => item.word).toList(growable: false),
        <String>['alpha', 'bravo', 'charlie'],
      );

      final secondRound = state.beginPracticeBatch(
        cursorKey: 'practice:scope-full',
        sourceWords: words,
        batchSize: words.length,
        cursorAdvance: 1,
      );
      expect(
        secondRound.map((item) => item.word).toList(growable: false),
        <String>['bravo', 'charlie', 'alpha'],
      );

      final thirdRound = state.beginPracticeBatch(
        cursorKey: 'practice:scope-full',
        sourceWords: words,
        batchSize: words.length,
        cursorAdvance: 1,
      );
      expect(
        thirdRound.map((item) => item.word).toList(growable: false),
        <String>['charlie', 'alpha', 'bravo'],
      );

      final dashboard = settings.loadPracticeDashboard();
      expect(dashboard.launchCursors, containsPair('practice:scope-full', 0));
    },
  );

  test('practice round settings persist and preview the saved cursor', () {
    final database = _MemoryDatabaseService();
    final settings = settingsFor(database);
    final state = AppState(
      database: database,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
      practiceRepository: _MemoryPracticeRepository(database),
    );
    final words = <WordEntry>[_word('alpha'), _word('bravo'), _word('charlie')];

    state.updatePracticeRoundSettings(
      source: PracticeRoundSource.wrongNotebook,
      startMode: PracticeRoundStartMode.resumeCursor,
      roundSize: 2,
      shuffle: true,
      collapsed: false,
    );
    state.beginPracticeBatch(
      cursorKey: 'practice:round:test',
      sourceWords: words,
      batchSize: 2,
      cursorAdvance: 2,
    );

    expect(
      state.previewPracticeBatchStartIndex(
        cursorKey: 'practice:round:test',
        sourceWords: words,
      ),
      2,
    );

    final dashboard = settings.loadPracticeDashboard();
    expect(dashboard.roundSettings.source, PracticeRoundSource.wrongNotebook);
    expect(
      dashboard.roundSettings.startMode,
      PracticeRoundStartMode.resumeCursor,
    );
    expect(dashboard.roundSettings.roundSize, 2);
    expect(dashboard.roundSettings.shuffle, isTrue);
    expect(dashboard.roundSettings.collapsed, isFalse);
  });

  test(
    'wrong notebook keeps weak words in stored order and supports cleanup',
    () {
      final database = _MemoryDatabaseService();
      final settings = settingsFor(database);
      final state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
        practiceRepository: _MemoryPracticeRepository(database),
      );

      state.recordPracticeSession(
        title: 'Round 1',
        total: 2,
        remembered: 1,
        rememberedWords: const <String>['charlie'],
        weakWords: const <String>['bravo'],
        rememberedEntries: <WordEntry>[_word('charlie', id: 3)],
        weakEntries: <WordEntry>[_word('bravo', id: 2)],
        weakReasonIdsByWord: const <String, List<String>>{
          'bravo': <String>['meaning'],
        },
      );
      state.recordPracticeSession(
        title: 'Round 2',
        total: 2,
        remembered: 1,
        rememberedWords: const <String>['charlie'],
        weakWords: const <String>['alpha'],
        rememberedEntries: <WordEntry>[_word('charlie', id: 3)],
        weakEntries: <WordEntry>[_word('alpha', id: 1)],
        weakReasonIdsByWord: const <String, List<String>>{
          'alpha': <String>['spelling', 'meaning'],
        },
      );

      expect(
        state.practiceWrongNotebookEntries.map((item) => item.word).toList(),
        <String>['alpha', 'bravo'],
      );
      expect(state.practiceWeakReasonsForWord(_word('alpha', id: 1)), <String>[
        'spelling',
        'meaning',
      ]);
      expect(state.practiceSessionHistory.first.title, 'Round 2');
      expect(state.practiceSessionHistory.first.weakReasonCounts, <String, int>{
        'spelling': 1,
        'meaning': 1,
      });

      expect(state.dismissPracticeWeakWord(_word('alpha', id: 1)), isTrue);
      expect(
        state.practiceWrongNotebookEntries.map((item) => item.word).toList(),
        <String>['bravo'],
      );
      expect(state.practiceWeakReasonsForWord(_word('alpha', id: 1)), isEmpty);

      final removed = state.clearPracticeWeakWords();
      expect(removed, 1);
      expect(state.practiceWrongNotebookEntries, isEmpty);

      final dashboard = settings.loadPracticeDashboard();
      expect(dashboard.weakWords, isEmpty);
    },
  );

  test(
    'wrong notebook keeps duplicate headwords distinct when tracked entries have stable identity',
    () {
      final database = _MemoryDatabaseService();
      final settings = settingsFor(database);
      final state = AppState(
        database: database,
        settings: settings,
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(database, settings: settings),
        practiceRepository: _MemoryPracticeRepository(database),
      );

      const setPut = WordEntry(
        id: 11,
        wordbookId: 1,
        word: 'set',
        entryUid: 'set-put',
        primaryGloss: '放置',
        fields: <WordFieldItem>[
          WordFieldItem(key: 'meaning', label: 'Meaning', value: '放置'),
        ],
        rawContent: '放置',
      );
      const setCollection = WordEntry(
        id: 12,
        wordbookId: 1,
        word: 'set',
        entryUid: 'set-collection',
        primaryGloss: '集合',
        fields: <WordFieldItem>[
          WordFieldItem(key: 'meaning', label: 'Meaning', value: '集合'),
        ],
        rawContent: '集合',
      );

      state.recordPracticeSession(
        title: 'Identity round',
        total: 2,
        remembered: 0,
        rememberedWords: const <String>[],
        weakWords: const <String>['set', 'set'],
        weakEntries: const <WordEntry>[setPut, setCollection],
        weakReasonIdsByWord: const <String, List<String>>{
          'set': <String>['meaning'],
        },
      );

      final wrongNotebook = state.practiceWrongNotebookEntries;
      expect(wrongNotebook, hasLength(2));
      expect(
        wrongNotebook.map((entry) => entry.entryUid).toList(growable: false),
        <String?>['set-put', 'set-collection'],
      );
    },
  );
}

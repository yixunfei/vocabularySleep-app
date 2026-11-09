import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/wordbook.dart';
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/models/play_config.dart';
import 'package:vocabulary_sleep_app/src/services/playback_service.dart';
import 'package:vocabulary_sleep_app/src/repositories/wordbook_repository.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'test_support/app_state_test_doubles.dart';

class _ReloadRepository extends DatabaseWordbookRepository {
  _ReloadRepository(super.database);
  int wholeBookReads = 0;
  int idPageReads = 0;
  int directPageReads = 0;
  int historyQueries = 0;
  int rankQueries = 0;

  @override
  int? findSearchOffsetByWordId(
    int wordbookId, {
    required int wordId,
    required String query,
    required String mode,
  }) {
    rankQueries++;
    return super.findSearchOffsetByWordId(
      wordbookId,
      wordId: wordId,
      query: query,
      mode: mode,
    );
  }

  bool failCollectionWrite = false;

  @override
  bool upsertWord(
    int wordbookId,
    WordEntryPayload payload, {
    bool refreshWordbookCount = true,
  }) {
    if (failCollectionWrite) {
      throw StateError('Injected collection write failure');
    }
    return super.upsertWord(
      wordbookId,
      payload,
      refreshWordbookCount: refreshWordbookCount,
    );
  }

  @override
  void deleteWordByEntryIdentity(int wordbookId, WordEntry entry) {
    if (failCollectionWrite) {
      throw StateError('Injected collection write failure');
    }
    super.deleteWordByEntryIdentity(wordbookId, entry);
  }

  @override
  List<int> findWordIdsByCollectionKeys(
    int wordbookId,
    List<int> ids,
    Set<String> keys, {
    bool trackedHistory = false,
  }) {
    if (trackedHistory) historyQueries++;
    return super.findWordIdsByCollectionKeys(
      wordbookId,
      ids,
      keys,
      trackedHistory: trackedHistory,
    );
  }

  Future<void> Function()? beforeSnapshot;
  Future<void> Function(int)? beforeRead;

  @override
  List<WordEntry> getWordsLite(
    int wordbookId, {
    int limit = 100,
    int offset = 0,
  }) {
    directPageReads++;
    return super.getWordsLite(wordbookId, limit: limit, offset: offset);
  }

  @override
  List<WordEntry> getWordsLiteByIds(int wordbookId, List<int> ids) {
    idPageReads++;
    return super.getWordsLiteByIds(wordbookId, ids);
  }

  @override
  Future<void> syncBuiltInWordbooksCatalog() async {}

  @override
  Future<List<WordEntry>> getWordsLiteAsync(
    int wordbookId, {
    int limit = 100,
    int offset = 0,
  }) async {
    if (limit < 0 || limit > 100) wholeBookReads++;
    await beforeRead?.call(wordbookId);
    final entries = await super.getWordsLiteAsync(
      wordbookId,
      limit: limit,
      offset: offset,
    );
    if (beforeSnapshot == null || entries is! IndexedWordEntries) {
      return entries;
    }
    return IndexedWordEntries(
      orderedIds: entries.orderedIds,
      initialEntries: const [],
      loadIds: (ids) => getWordsLiteByIds(wordbookId, ids),
      snapshotLoader: () async {
        await beforeSnapshot!();
        return entries.snapshot();
      },
    );
  }
}

class _HoldingPlayback extends TrackingPlaybackService {
  late List<WordEntry> preparedWords;

  @override
  Future<PreparedPlaySession> preparePlay({
    required List<WordEntry> words,
    required int startIndex,
    required PlayConfig config,
    WordResolveCallback? resolveWord,
    WordChangeCallback? onWordChanged,
    UnitChangeCallback? onUnitChanged,
    void Function()? onFinished,
  }) {
    preparedWords = words;
    return super.preparePlay(
      words: words,
      startIndex: startIndex,
      config: config,
      resolveWord: resolveWord,
      onWordChanged: onWordChanged,
      onUnitChanged: onUnitChanged,
      onFinished: onFinished,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  const secure = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory root;
  late AppDatabaseService database;
  late _ReloadRepository repository;
  late AppState state;
  late Wordbook book;
  late _HoldingPlayback playback;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('wordbook_reload_');
    AppLogService.instance.resetForTest();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    messenger.setMockMethodCallHandler(secure, (_) async => null);
    database = AppDatabaseService(WordbookImportService());
    await database.init();
    await database.importWordbook(
      sourcePath: 'custom:reload',
      name: 'Large book',
      entries: [
        for (var i = 0; i < 2000; i++)
          WordEntryPayload(word: 'entry$i', sortIndex: i, fields: const []),
      ],
    );
    repository = _ReloadRepository(database);
    playback = _HoldingPlayback();
    final settings = SettingsService(database);
    state = AppState(
      database: database,
      settings: settings,
      wordbookRepository: repository,
      playback: playback,
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
    );
    await state.init();
    book = state.wordbooks.singleWhere((b) => b.path == 'custom:reload');
    await state.selectWordbook(book);
    expect(state.selectedWordbookLoaded, isFalse);
    repository.wholeBookReads = 0;
  });

  tearDown(() async {
    state.dispose();
    database.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(secure, null);
    await root.delete(recursive: true);
  });

  test(
    'exact text focus reaches the last word without decoding its prefix',
    () async {
      await state.selectWordbook(book, focusWord: 'entry1999');
      expect(state.currentWord?.word, 'entry1999');
      expect(repository.idPageReads, lessThanOrEqualTo(1));
      repository.idPageReads = 0;
      state.selectWordByText('missing');
      state.selectWordByText('ENTRY1999');
      state.selectWordByText(' entry1999');
      expect(state.currentWord?.word, 'entry1999');
      expect(repository.idPageReads, 0);
      state.selectWordByText('entry1200');
      expect(state.currentWord?.word, 'entry1200');
      expect(repository.idPageReads, 1);
    },
  );

  test('exact text chooses first current sort position among homographs', () async {
    final sql = sqlite3.open(database.dbPath);
    try {
      sql.execute(
        "UPDATE words SET word='same',sort_index=-10 WHERE wordbook_id=? AND word='entry1500'",
        [book.id],
      );
      sql.execute(
        "UPDATE words SET word='same',sort_index=-20 WHERE wordbook_id=? AND word='entry1600'",
        [book.id],
      );
      final expected = sql.select(
        "SELECT id FROM words WHERE wordbook_id=? AND word='same' ORDER BY sort_index,id",
        [book.id],
      );
      expect(expected, hasLength(2));
      await state.selectWordbook(book, focusWord: 'same');
      expect(state.currentWord?.id, expected.first['id']);
      expect(repository.idPageReads, 0);
      expect(
        repository.findWordIdsByExactText(book.id, 'same').toSet(),
        expected.map((r) => r['id']).toSet(),
      );
      expect(repository.findWordIdsByExactText(-1, 'same'), isEmpty);
      expect(repository.findWordIdsByExactText(book.id, 'Same'), isEmpty);
      expect(repository.findWordIdsByExactText(book.id, 'same%'), isEmpty);
      await state.preparePlay();
      await state.startPreparedPlay();
      state.setSearchMode(SearchMode.word);
      await state.setSearchQuery('entry1500');
      expect(state.visibleWords.map((entry) => entry.id), [
        expected.last['id'],
      ]);
      repository.idPageReads = 0;
      await state.selectWordbook(book);
      // The playing ID is outside this search, but its homograph is inside.
      expect(state.searchQuery, 'entry1500');
      expect(state.visibleWords.map((entry) => entry.id), [
        expected.last['id'],
      ]);
      expect(repository.idPageReads, lessThanOrEqualTo(1));
    } finally {
      sql.dispose();
    }
  });

  test(
    'recorded cross-book representative avoids full history queries',
    () async {
      await state.loadSelectedWordbook();
      final target = database
          .getWordsLite(book.id, limit: 1, offset: 1999)
          .single;
      await database.importWordbook(
        sourcePath: 'custom:history546',
        name: 'Other history book',
        entries: [WordEntryPayload(word: target.word, fields: const [])],
      );
      final otherBook = database.getWordbooks().singleWhere(
        (b) => b.path == 'custom:history546',
      );
      final recorded = database.getWordsLite(otherBook.id, limit: 1).single;
      state.recordPracticeSession(
        title: 'recorded representative',
        total: 1,
        remembered: 0,
        rememberedWords: const [],
        weakWords: [target.word],
        weakEntries: [recorded],
      );
      repository.historyQueries = 0;
      expect(state.practiceWrongNotebookEntries.map((entry) => entry.id), [
        recorded.id,
      ]);
      expect(
        state.practiceWrongNotebookEntries.single.wordbookId,
        otherBook.id,
      );
      expect(repository.historyQueries, 0);
      // A later bare-word request must still choose this book, not the recorded
      // homograph from another book, even though full identities share a key.
      state.recordPracticeSession(
        title: 'legacy scope first',
        total: 1,
        remembered: 0,
        rememberedWords: const [],
        weakWords: [target.word],
      );
      expect(repository.historyQueries, 1);
      expect(state.practiceWrongNotebookEntries.single.id, target.id);
      expect(state.practiceWrongNotebookEntries.single.wordbookId, book.id);
      expect(repository.historyQueries, 1);
    },
  );

  test('sparse legacy practice history decodes only matched pages', () async {
    await state.loadSelectedWordbook();
    final target = database
        .getWordsLite(book.id, limit: 1, offset: 1999)
        .single;
    repository.idPageReads = 0;
    state.recordPracticeSession(
      title: 'history projection',
      total: 1,
      remembered: 0,
      rememberedWords: const [],
      weakWords: ['  ${target.word.toUpperCase()}  '],
    );
    expect(repository.historyQueries, 1);
    repository.historyQueries = 0;
    expect(state.recentWeakWordEntries.map((entry) => entry.id), [target.id]);
    expect(repository.historyQueries, 0);
    expect(repository.idPageReads, lessThanOrEqualTo(1));
  });

  test('concurrent task additions only add one copy', () async {
    final target = database.getWordsLite(book.id, limit: 1).single;
    final added = await Future.wait([
      state.addPracticeWordsToTask([target]),
      state.addPracticeWordsToTask([target]),
    ]);
    expect(added, unorderedEquals([0, 1]));
    expect(state.isTaskEntry(target), isTrue);
    final taskBook = state.wordbooks.singleWhere(
      (b) => b.path == 'builtin:task',
    );
    expect(database.getWords(taskBook.id).single.word, target.word);
  });

  test('collection add counts exclude rolled-back writes', () async {
    final target = database.getWordsLite(book.id, limit: 1).single;
    repository.failCollectionWrite = true;
    expect(await state.addPracticeWordsToTask([target]), 0);
    expect(await state.addPracticeWordsToFavorites([target]), 0);
    expect(state.isTaskEntry(target), isFalse);
    expect(state.isFavoriteEntry(target), isFalse);
  });

  test(
    'sparse task and favorite caches decode only matched pages and invalidate',
    () async {
      await state.loadSelectedWordbook();
      final target = database
          .getWordsLite(book.id, limit: 1, offset: 1999)
          .single;
      await state.toggleFavorite(target);
      await state.addPracticeWordsToTask([target]);
      repository.idPageReads = 0;
      expect(state.practiceFavoriteEntries.map((entry) => entry.id), [
        target.id,
      ]);
      expect(state.practiceTaskEntries.map((entry) => entry.id), [target.id]);
      expect(repository.idPageReads, lessThanOrEqualTo(1));
      final reads = repository.idPageReads;
      expect(state.practiceFavoriteEntries, hasLength(1));
      expect(repository.idPageReads, reads);
      await state.toggleFavorite(target);
      repository.idPageReads = 0;
      expect(state.practiceFavoriteEntries, isEmpty);
      expect(state.practiceTaskEntries.map((entry) => entry.id), [target.id]);
      expect(repository.idPageReads, lessThanOrEqualTo(1));
    },
  );

  test(
    'collection projection uses loaded owner while another book is loading',
    () async {
      await database.importWordbook(
        sourcePath: 'custom:other544',
        name: 'Other',
        entries: [
          for (var i = 0; i < 2000; i++)
            WordEntryPayload(word: 'other$i', sortIndex: i, fields: const []),
        ],
      );
      await state.refreshBuiltInWordbookCatalog();
      await state.loadSelectedWordbook();
      final target = database
          .getWordsLite(book.id, limit: 1, offset: 1999)
          .single;
      await state.toggleFavorite(target);
      final other = state.wordbooks.singleWhere(
        (b) => b.path == 'custom:other544',
      );
      final entered = Completer<void>();
      final release = Completer<void>();
      repository.beforeRead = (id) async {
        if (id == other.id) {
          entered.complete();
          await release.future;
        }
      };
      final pending = state.selectWordbook(other, focusWord: 'other1999');
      await entered.future;
      expect(state.selectedWordbook?.id, other.id);
      expect(state.practiceFavoriteEntries.map((entry) => entry.id), [
        target.id,
      ]);
      state.selectWordByText('entry1999');
      expect(state.currentWord?.id, target.id);
      release.complete();
      await pending;
      expect(state.currentWord?.word, 'other1999');
      expect(state.practiceFavoriteEntries, isEmpty);
    },
  );

  for (final task in [false, true]) {
    test(
      'collection rollback keeps loaded owner during selection: task=$task',
      () async {
        await database.importWordbook(
          sourcePath: 'custom:pending585',
          name: 'Pending',
          entries: [
            for (var i = 0; i < 2000; i++)
              WordEntryPayload(
                word: 'pending$i',
                sortIndex: i,
                fields: const [],
              ),
          ],
        );
        await state.refreshBuiltInWordbookCatalog();
        await state.loadSelectedWordbook();
        final scope = state.words;
        final target = database
            .getWordsLite(book.id, limit: 1, offset: 1999)
            .single;
        Future<void> toggle() =>
            task ? state.toggleTaskWord(target) : state.toggleFavorite(target);
        await toggle();
        final other = state.wordbooks.firstWhere(
          (b) => b.path == 'custom:pending585',
        );
        final entered = Completer<void>(), release = Completer<void>();
        repository.beforeRead = (id) async {
          if (id == other.id) {
            entered.complete();
            await release.future;
          }
        };
        final pending = state.selectWordbook(other, focusWord: 'pending1999');
        await entered.future;
        try {
          repository.failCollectionWrite = true;
          await toggle();
          expect(state.selectedWordbook?.id, other.id);
          expect(identical(state.words, scope), true);
          expect(
            (task ? state.practiceTaskEntries : state.practiceFavoriteEntries)
                .map((w) => w.id),
            [target.id],
          );
        } finally {
          release.complete();
          await pending;
        }
        expect(state.currentWord?.word, 'pending1999');
      },
    );

    test(
      'selected collection rolls back its own changed view: task=$task',
      () async {
        final target = database
            .getWordsLite(book.id, limit: 1, offset: 1999)
            .single;
        final other = database
            .getWordsLite(book.id, limit: 1, offset: 1998)
            .single;
        Future<void> toggle(WordEntry word) =>
            task ? state.toggleTaskWord(word) : state.toggleFavorite(word);
        await toggle(target);
        final special = state.wordbooks.firstWhere(
          (b) => b.path == (task ? 'builtin:task' : 'builtin:favorites'),
        );
        await state.selectWordbook(special);
        await state.loadSelectedWordbook();
        final before = state.words.map((w) => w.toJsonMap()).toList();
        final current = state.currentWord?.id;
        repository.failCollectionWrite = true;
        await toggle(target);
        expect(state.words.map((w) => w.toJsonMap()), before);
        expect(state.currentWord?.id, current);
        expect(state.selectedWordbook?.id, special.id);
        await toggle(other);
        expect(state.words.map((w) => w.toJsonMap()), before);
        expect(
          task ? state.isTaskEntry(other) : state.isFavoriteEntry(other),
          false,
        );
        expect(
          task ? state.isTaskEntry(target) : state.isFavoriteEntry(target),
          true,
        );
        repository.failCollectionWrite = false;
        await toggle(target);
        expect(state.words, isEmpty);
      },
    );

    test(
      'collection mutation retains unrelated indexed scope: task=$task',
      () async {
        await state.loadSelectedWordbook();
        final scope = state.words;
        expect(scope, isA<IndexedWordEntries>());
        final target = database
            .getWordsLite(book.id, limit: 1, offset: 1999)
            .single;
        final previousCurrent = state.currentWord?.id;
        Future<void> toggle() =>
            task ? state.toggleTaskWord(target) : state.toggleFavorite(target);
        bool contains() =>
            task ? state.isTaskEntry(target) : state.isFavoriteEntry(target);
        repository.idPageReads = 0;
        repository.failCollectionWrite = true;
        await toggle();
        expect(contains(), false);
        expect(identical(state.words, scope), true);
        expect(state.currentWord?.id, previousCurrent);
        expect(state.selectedWordbook?.id, book.id);
        expect(repository.idPageReads, 0);
        repository.failCollectionWrite = false;
        await toggle();
        expect(contains(), true);
        expect(identical(state.words, scope), true);
        expect(repository.idPageReads, 0);
        repository.failCollectionWrite = true;
        await toggle();
        expect(contains(), true);
        expect(identical(state.words, scope), true);
        expect(repository.idPageReads, 0);
        repository.failCollectionWrite = false;
        await toggle();
        expect(contains(), false);
        expect(repository.idPageReads, 0);
      },
    );
  }

  test('renaming a deferred book does not materialize its words', () async {
    await state.renameWordbook(book, 'Renamed');
    expect(state.selectedWordbook?.name, 'Renamed');
    expect(state.selectedWordbookLoaded, isFalse);
    expect(state.visibleWordCount, 2000);
    expect(repository.wholeBookReads, 0);
  });

  test(
    'explicit load, progress and today plan keep indexed rows bounded',
    () async {
      expect(await state.loadSelectedWordbook(), isTrue);
      expect(state.words, isA<IndexedWordEntries>());
      expect(state.words.length, 2000);
      final entries = state.words as IndexedWordEntries;
      expect(entries.retainedWordCount, lessThanOrEqualTo(60));
      expect(repository.idPageReads, 0);
      expect(state.currentWordbookLearningProgressReport, isNotNull);
      expect(state.learningTodayPlan()!.fresh.length, 10);
      expect(state.practiceTaskEntries, isEmpty);
      expect(state.recentRememberedWordEntries, isEmpty);
      expect(state.recentWeakWordEntries, isEmpty);
      expect(repository.idPageReads, 0);
      final last = entries.last;
      expect(last.word, 'entry1999');
      expect(state.findVisibleWordOffsetForEntry(last), 1999);
      await state.selectWordEntry(last);
      expect(state.currentWord?.id, last.id);
      expect(repository.idPageReads, 1);
      expect(entries.retainedWordCount, lessThanOrEqualTo(240));
    },
  );

  for (final prepare in [true, false]) {
    for (final action in ['stop', 'select', 'dispose', 'error']) {
      test(
        '${prepare ? 'prepare' : 'play'} snapshot handles $action',
        () async {
          final entered = Completer<void>();
          final release = Completer<void>();
          repository.beforeSnapshot = () async {
            entered.complete();
            await release.future;
            if (action == 'error') throw StateError('snapshot unavailable');
          };
          final pending = prepare ? state.preparePlay() : state.play();
          await entered.future;
          expect(playback.prepareCalls + playback.playWordsCalls, 0);
          if (action == 'stop') await state.stop();
          if (action == 'select') await state.selectWordbook(book);
          if (action == 'dispose') state.dispose();
          release.complete();
          await pending;
          expect(playback.prepareCalls + playback.playWordsCalls, 0);
          expect(state.isPlaying, isFalse);
        },
      );
    }
  }

  test('newer playback request supersedes an unfinished snapshot', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    var snapshots = 0;
    repository.beforeSnapshot = () async {
      snapshots++;
      if (snapshots == 1) {
        entered.complete();
        await release.future;
      }
    };
    final first = state.preparePlay();
    await entered.future;
    await state.preparePlay();
    expect(playback.prepareCalls, 1);
    release.complete();
    await first;
    expect(playback.prepareCalls, 1);
  });

  for (final scope in ['deferred', 'loaded', 'search', 'small-search']) {
    test(
      'visible page contract bounds $scope without silent truncation',
      () async {
        if (scope == 'loaded') await state.loadSelectedWordbook();
        if (scope == 'small-search') {
          await database.importWordbook(
            sourcePath: 'custom:small-page',
            name: 'Small',
            entries: [
              for (var i = 0; i < 3; i++)
                WordEntryPayload(word: 'entry1-$i', fields: const []),
            ],
          );
          final small = database.getWordbooks().singleWhere(
            (b) => b.path == 'custom:small-page',
          );
          await state.selectWordbook(small);
        }
        final search = scope.contains('search');
        if (search) {
          await state.setSearchCriteria(query: 'entry1', mode: SearchMode.word);
        }
        final reads = (
          repository.directPageReads,
          repository.idPageReads,
          repository.wholeBookReads,
        );
        for (final limit in [101, 100000]) {
          expect(
            () => state.getVisibleWordsPage(limit: limit),
            throwsRangeError,
          );
        }
        expect(state.getVisibleWordsPage(limit: 0), isEmpty);
        expect(state.getVisibleWordsPage(limit: -1), isEmpty);
        expect((
          repository.directPageReads,
          repository.idPageReads,
          repository.wholeBookReads,
        ), reads);
        final id = state.selectedWordbook!.id;
        for (final offset in [0, 100]) {
          final expected = search
              ? database.searchWordsLite(
                  id,
                  query: 'entry1',
                  mode: 'word',
                  limit: 100,
                  offset: offset,
                )
              : database.getWordsLite(id, limit: 100, offset: offset);
          expect(
            state
                .getVisibleWordsPage(limit: 100, offset: offset)
                .map((w) => w.id),
            expected.map((w) => w.id),
          );
        }
        expect(
          state.getVisibleWordsPage(limit: 100, offset: -1).map((w) => w.id),
          state.getVisibleWordsPage(limit: 100).map((w) => w.id),
        );
        if (scope == 'deferred' || scope == 'search') {
          expect(state.selectedWordbookLoaded, isFalse);
          expect(state.words, isEmpty);
        }
      },
    );
  }

  for (final scope in ['deferred', 'loaded', 'search']) {
    test('prefix target position uses bounded $scope scope', () async {
      if (scope == 'loaded') await state.loadSelectedWordbook();
      if (scope == 'search') {
        state.setSearchMode(SearchMode.word);
        await state.setSearchQuery('entry19');
      }
      repository.idPageReads = 0;
      repository.rankQueries = 0;
      final wholeReads = repository.wholeBookReads;
      expect(state.jumpByPrefix('entry1999'), isTrue);
      final target = state.currentWord!;
      expect(target.word, 'entry1999');
      expect(
        state.findVisibleWordOffsetForEntry(target),
        scope == 'search' ? 110 : 1999,
      );
      expect(repository.rankQueries, scope == 'deferred' ? 1 : 0);
      expect(repository.wholeBookReads, wholeReads);
      expect(repository.idPageReads, lessThanOrEqualTo(1));
      expect(state.jumpByPrefix('absent-prefix'), isFalse);
      expect(state.currentWord!.id, target.id);
      expect(
        state.findVisibleWordOffsetForEntry(
          WordEntry(
            id: target.id,
            wordbookId: -1,
            word: target.word,
            meaning: '',
            fields: const [],
          ),
        ),
        isNull,
      );
    });
  }

  test('catalog refresh retains deferred state', () async {
    await state.refreshBuiltInWordbookCatalog();
    expect(repository.wholeBookReads, 0);
    expect(state.selectedWordbookLoaded, isFalse);
  });

  for (final search in [false, true]) {
    test(
      'prepared playback retains ${search ? "search" : "book"} scope across deletion',
      () async {
        if (search) {
          state.setSearchMode(SearchMode.word);
          await state.setSearchQuery('entry1');
        }
        await state.preparePlay();
        final original = database
            .getWordsLite(book.id, limit: 1, offset: 1200)
            .single;
        final originalIndex = playback.preparedWords.indexWhere(
          (entry) => entry.id == original.id,
        );
        expect(originalIndex, greaterThanOrEqualTo(0));
        expect(playback.preparedWords.length, search ? 1111 : 2000);
        await state.deleteWord(original);
        expect(playback.preparedWords.length, search ? 1111 : 2000);
        expect(playback.preparedWords[originalIndex].word, original.word);
      },
    );
  }

  test(
    'batch import uses fresh metadata without discarded whole-book read',
    () async {
      expect(
        await state.importWordsBatch([
          const WordEntryPayload(word: 'added', fields: []),
        ]),
        1,
      );
      expect(repository.wholeBookReads, 0);
      expect(state.selectedWordbookLoaded, isFalse);
      expect(state.visibleWordCount, 2001);
      expect(
        state
            .getVisibleWordsPage(
              limit: 1,
              offset: state.findVisibleWordOffsetByPrefix('added')!,
            )
            .single
            .word,
        'added',
      );
    },
  );

  test('delete refreshes metadata without loading a discarded scope', () async {
    final entry = state.getVisibleWordsPage(limit: 1).single;
    await state.deleteWord(entry);
    expect(repository.wholeBookReads, 0);
    expect(state.selectedWordbookLoaded, isFalse);
    expect(state.visibleWordCount, 1999);
    expect(state.getVisibleWordsPage(limit: 1).single.word, 'entry1');
  });

  test(
    'focused save performs one full load and selects the saved word',
    () async {
      expect(await state.saveWord(word: 'new focus', fields: const []), isTrue);
      expect(repository.wholeBookReads, 1);
      expect(state.selectedWordbookLoaded, isTrue);
      expect(state.selectedWordbook?.wordCount, 2001);
      expect(state.words.length, 2001);
      expect(state.currentWord?.word, 'new focus');
    },
  );

  test('metadata refresh keeps an explicitly loaded book loaded', () async {
    expect(await state.loadSelectedWordbook(), isTrue);
    repository.wholeBookReads = 0;
    await state.renameWordbook(book, 'Loaded rename');
    expect(state.selectedWordbookLoaded, isTrue);
    expect(state.words.length, 2000);
    expect(repository.wholeBookReads, 1);
  });

  test(
    'creating a new book does not reload the previous large selection',
    () async {
      expect(await state.loadSelectedWordbook(), isTrue);
      repository.wholeBookReads = 0;
      await state.createWordbook('New empty book');
      expect(state.selectedWordbook?.name, 'New empty book');
      expect(state.words, isEmpty);
      expect(repository.wholeBookReads, 0);
    },
  );
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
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
  Future<void> Function()? beforeSnapshot;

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

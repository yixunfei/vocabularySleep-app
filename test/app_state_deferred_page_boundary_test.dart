import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry_window.dart';
import 'package:vocabulary_sleep_app/src/models/wordbook_page_cursor.dart';
import 'package:vocabulary_sleep_app/src/repositories/wordbook_repository.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'test_support/app_state_test_doubles.dart';

class _PageRepository extends DatabaseWordbookRepository {
  _PageRepository(super.database);
  int fullReads = 0;
  int pageReads = 0;
  int cursorReads = 0;
  int anchorReads = 0;
  int maxLimit = 0;

  @override
  List<WordEntry>? getWordsLiteAroundId(
    int id, {
    required int wordId,
    required int beforeCount,
    required int limit,
  }) {
    anchorReads++;
    maxLimit = math.max(maxLimit, limit);
    return super.getWordsLiteAroundId(
      id,
      wordId: wordId,
      beforeCount: beforeCount,
      limit: limit,
    );
  }

  @override
  List<WordEntry> getWords(int id, {int limit = 100, int offset = 0}) {
    fullReads++;
    return super.getWords(id, limit: limit, offset: offset);
  }

  @override
  List<WordEntry> getWordsLite(int id, {int limit = 100, int offset = 0}) {
    pageReads++;
    maxLimit = math.max(maxLimit, limit);
    return super.getWordsLite(id, limit: limit, offset: offset);
  }

  @override
  List<WordEntry> getWordsLiteAtCursor(
    WordbookPageCursor cursor, {
    int limit = 60,
  }) {
    cursorReads++;
    maxLimit = math.max(maxLimit, limit);
    return super.getWordsLiteAtCursor(cursor, limit: limit);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  const secure = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  const count = 100181;
  late Directory root;
  late AppDatabaseService database;
  late Database reference;
  late _PageRepository repository;
  late AppState state;
  late int bookId;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('deferred_boundary_');
    AppLogService.instance.resetForTest();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathChannel, (_) async => root.path);
    messenger.setMockMethodCallHandler(secure, (_) async => null);
    database = AppDatabaseService(WordbookImportService());
    await database.init();
    final seed = sqlite3.open(database.dbPath);
    try {
      seed.execute(
        "INSERT INTO wordbooks(name,path,word_count) VALUES('Boundary','custom:boundary',?)",
        [count],
      );
      bookId = seed.lastInsertRowId;
      seed.execute(
        '''
        WITH RECURSIVE entries(n) AS (
          SELECT 0 UNION ALL SELECT n+1 FROM entries WHERE n<?
        ) INSERT INTO words(wordbook_id,word,search_word,search_word_compact,sort_index)
        SELECT ?, 'entry'||n, 'entry'||n, 'entry'||n, n/2 FROM entries
      ''',
        [count - 1, bookId],
      );
    } finally {
      seed.dispose();
    }
    reference = sqlite3.open(database.dbPath, mode: OpenMode.readOnly);
    repository = _PageRepository(database);
    final settings = SettingsService(database);
    state = AppState(
      database: database,
      settings: settings,
      wordbookRepository: repository,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
    );
    await state.init();
    await state.selectWordbook(
      state.wordbooks.singleWhere((b) => b.id == bookId),
    );
    repository.fullReads = 0;
    repository.maxLimit = 0;
  });

  tearDown(() async {
    state.dispose();
    reference.dispose();
    database.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathChannel, null);
    messenger.setMockMethodCallHandler(secure, null);
    await root.delete(recursive: true);
  });

  List<int> expected(int offset, int limit) => reference
      .select(
        'SELECT id FROM words WHERE wordbook_id=? ORDER BY sort_index,id LIMIT ? OFFSET ?',
        [bookId, limit, offset],
      )
      .map((r) => r['id'] as int)
      .toList();

  void expectUnloaded() {
    expect(state.selectedWordbookLoaded, isFalse);
    expect(state.words, isEmpty);
    expect(repository.fullReads, 0);
    expect(repository.maxLimit, lessThanOrEqualTo(60));
  }

  test(
    'known rank supplies first window then adjacent cursors; criteria clears anchor',
    () async {
      final target = database
          .getWordsLite(bookId, limit: 1, offset: 100041)
          .single;
      expect(state.findVisibleWordOffsetForEntry(target), 100041);
      final reads = repository.pageReads;
      expect(
        state.getVisibleWordsPage(limit: 60, offset: 100020).map((w) => w.id),
        expected(100020, 60),
      );
      expect(repository.anchorReads, 1);
      expect(repository.pageReads, reads);
      expect(
        state.getVisibleWordsPage(limit: 60, offset: 100080).map((w) => w.id),
        expected(100080, 60),
      );
      expect(repository.cursorReads, 1);
      await state.setSearchCriteria(query: '', mode: SearchMode.word);
      expect(
        state.getVisibleWordsPage(limit: 60, offset: 100020).map((w) => w.id),
        expected(100020, 60),
      );
      expect(repository.anchorReads, 1);
      expect(repository.pageReads, reads + 1);
      expectUnloaded();
    },
  );

  test(
    'anchor SQL matches rank windows with tied ordering and partial tail',
    () {
      for (final rank in [0, 1, 59, 60, 100041, 100180]) {
        final offset = rank ~/ 60 * 60;
        final id = expected(rank, 1).single;
        final result = database.getWordsLiteAroundId(
          bookId,
          wordId: id,
          beforeCount: rank - offset,
          limit: 60,
        );
        expect(result?.map((w) => w.id), expected(offset, 60));
      }
      expect(
        database.getWordsLiteAroundId(
          bookId + 1,
          wordId: expected(60, 1).single,
          beforeCount: 0,
          limit: 60,
        ),
        isNull,
      );
      expect(
        database.getWordsLiteAroundId(
          bookId,
          wordId: -1,
          beforeCount: 0,
          limit: 60,
        ),
        isNull,
      );
      expect(
        database.getWordsLiteAroundId(
          bookId,
          wordId: expected(0, 1).single,
          beforeCount: 20,
          limit: 60,
        ),
        isNull,
      );
      expect(
        () => database.getWordsLiteAroundId(
          bookId,
          wordId: 1,
          beforeCount: 60,
          limit: 60,
        ),
        throwsRangeError,
      );
      expect(
        () => database.getWordsLiteAroundId(
          bookId,
          wordId: 1,
          beforeCount: 0,
          limit: 101,
        ),
        throwsRangeError,
      );
      expectUnloaded();
    },
  );

  test(
    'ranked anchor reads current database sort instead of stale entry sort',
    () {
      final stale = database
          .getWordsLite(bookId, limit: 1, offset: 100041)
          .single;
      final writer = sqlite3.open(database.dbPath);
      try {
        writer.execute('UPDATE words SET sort_index=999999 WHERE id=?', [
          stale.id,
        ]);
      } finally {
        writer.dispose();
      }
      expect(state.findVisibleWordOffsetForEntry(stale), count - 1);
      final reads = repository.pageReads;
      expect(
        state.getVisibleWordsPage(limit: 60, offset: 100140).map((w) => w.id),
        expected(100140, 60),
      );
      expect(repository.anchorReads, 1);
      expect(repository.pageReads, reads);
      expectUnloaded();
    },
  );

  test('zero-offset first page keeps direct query despite a known anchor', () {
    final target = database.getWordsLite(bookId, limit: 1, offset: 20).single;
    expect(state.findVisibleWordOffsetForEntry(target), 20);
    final reads = repository.pageReads;
    expect(
      state.getVisibleWordsPage(limit: 60).map((w) => w.id),
      expected(0, 60),
    );
    expect(repository.anchorReads, 0);
    expect(repository.pageReads, reads + 1);
    expectUnloaded();
  });

  test('deleted target falls back to current rank query', () {
    final target = database
        .getWordsLite(bookId, limit: 1, offset: 100041)
        .single;
    state.findVisibleWordOffsetForEntry(target);
    final writer = sqlite3.open(database.dbPath);
    try {
      writer.execute('DELETE FROM words WHERE id=?', [target.id]);
    } finally {
      writer.dispose();
    }
    final reads = repository.pageReads;
    expect(
      state.getVisibleWordsPage(limit: 60, offset: 100020).map((w) => w.id),
      expected(100020, 60),
    );
    expect(repository.anchorReads, 1);
    expect(repository.pageReads, reads + 1);
    expectUnloaded();
  });

  test(
    'deferred pages preserve offsets beyond 100000 and cached identities',
    () {
      expect(state.visibleWordCount, count);
      for (final offset in [
        99960,
        100020,
        100080,
        100140,
        100180,
        100200,
        100020,
      ]) {
        expect(
          state.getVisibleWordsPage(limit: 60, offset: offset).map((w) => w.id),
          expected(offset, 60),
          reason: 'offset=$offset',
        );
      }
      expect(repository.cursorReads, greaterThan(0));
      final reads = repository.pageReads + repository.cursorReads;
      expect(
        state.getVisibleWordsPage(limit: 60, offset: 100020).map((w) => w.id),
        expected(100020, 60),
      );
      expect(repository.pageReads + repository.cursorReads, reads);
      // Evict old pages and check that a later request still uses its real rank.
      for (var i = 0; i < 12; i++) {
        state.getVisibleWordsPage(limit: 60, offset: i * 600);
      }
      expect(
        state.getVisibleWordsPage(limit: 60, offset: 100080).map((w) => w.id),
        expected(100080, 60),
      );
      expect(
        state.getVisibleWordsPage(limit: 60, offset: 100020).map((w) => w.id),
        expected(100020, 60),
      );
      expectUnloaded();
    },
  );

  test('window crosses 100000 with bounded retention and exact last row', () {
    final window = WordEntryWindow(
      length: count,
      loadPage: state.getVisibleWordsPage,
    );
    for (final index in [
      0,
      99999,
      100000,
      100020,
      100080,
      100140,
      100180,
      100001,
      0,
    ]) {
      expect(
        window[index].id,
        expected(index, 1).single,
        reason: 'index=$index',
      );
      expect(window.retainedWordCount, lessThanOrEqualTo(240));
    }
    expectUnloaded();
  });

  test('negative and out of range coordinates never alias the 100000 page', () {
    expect(
      state.getVisibleWordsPage(limit: 60, offset: -20).map((w) => w.id),
      expected(0, 60),
    );
    for (final offset in [count, count + 100, 1 << 40]) {
      expect(state.getVisibleWordsPage(limit: 60, offset: offset), isEmpty);
    }
    final reads = repository.pageReads + repository.cursorReads;
    expect(state.getVisibleWordsPage(limit: 0, offset: 100020), isEmpty);
    expect(state.getVisibleWordsPage(limit: -1, offset: 100020), isEmpty);
    expect(repository.pageReads + repository.cursorReads, reads);
    expectUnloaded();
  });
}

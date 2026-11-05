import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/wordbook.dart';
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

  @override
  Future<void> syncBuiltInWordbooksCatalog() async {}

  @override
  Future<List<WordEntry>> getWordsLiteAsync(
    int wordbookId, {
    int limit = 100,
    int offset = 0,
  }) {
    if (limit > 100) wholeBookReads++;
    return super.getWordsLiteAsync(wordbookId, limit: limit, offset: offset);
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

  test('catalog refresh retains deferred state', () async {
    await state.refreshBuiltInWordbookCatalog();
    expect(repository.wholeBookReads, 0);
    expect(state.selectedWordbookLoaded, isFalse);
  });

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

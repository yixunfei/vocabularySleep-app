import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/wordbook.dart';
import 'package:vocabulary_sleep_app/src/repositories/wordbook_repository.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'test_support/app_state_test_doubles.dart';

class _PendingBooks extends DatabaseWordbookRepository {
  _PendingBooks(super.database);
  final books = [
    for (final id in [71, 72])
      Wordbook(
        id: id,
        name: 'Book $id',
        path: 'custom:$id',
        wordCount: 50000,
        createdAt: DateTime(2026),
      ),
  ];
  final requests = <({int id, Completer<List<WordEntry>> pending})>[];
  @override
  List<Wordbook> getWordbooks() => books;
  @override
  Future<List<WordEntry>> getWordsLiteAsync(
    int id, {
    int limit = 100000,
    int offset = 0,
  }) {
    final pending = Completer<List<WordEntry>>();
    requests.add((id: id, pending: pending));
    return pending.future;
  }

  void finish(int index) {
    final request = requests[index];
    request.pending.complete([
      WordEntry(
        id: request.id,
        wordbookId: request.id,
        word: 'Word ${request.id}',
      ),
    ]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late AppDatabaseService db;
  late AppState state;
  late _PendingBooks repository;
  var disposed = false;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUp(() async {
    AppLogService.instance.resetForTest();
    root = await Directory.systemTemp.createTemp('wordbook_coalescing_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => root.path);
    db = AppDatabaseService(WordbookImportService());
    await db.init();
    repository = _PendingBooks(db);
    final settings = SettingsService(db);
    state = AppState(
      database: db,
      settings: settings,
      wordbookRepository: repository,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(db, settings: settings),
    );
    disposed = false;
    await state.init();
    await state.selectWordbook(repository.books.first);
    expect(repository.requests, isEmpty);
  });
  tearDown(() async {
    if (!disposed) state.dispose();
    for (final request in repository.requests) {
      if (!request.pending.isCompleted) request.pending.complete([]);
    }
    await Future<void>.delayed(Duration.zero);
    db.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    await root.delete(recursive: true);
  });

  test('same selection shares one load and publishes once', () async {
    final version = state.wordsVersion;
    final first = state.loadSelectedWordbook();
    final second = state.loadSelectedWordbook();
    expect(repository.requests, hasLength(1));
    repository.finish(0);
    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(state.words.single.wordbookId, 71);
    expect(state.wordsVersion, version + 1);
    expect(await state.loadSelectedWordbook(), isTrue);
    expect(repository.requests, hasLength(1));
  });

  test('shared failure releases the request for retry', () async {
    final first = state.loadSelectedWordbook();
    final second = state.loadSelectedWordbook();
    final checks = [
      expectLater(first, throwsStateError),
      expectLater(second, throwsStateError),
    ];
    expect(repository.requests, hasLength(1));
    repository.requests.single.pending.completeError(StateError('load failed'));
    await Future.wait(checks);
    expect(state.selectedWordbookLoaded, isFalse);
    final retry = state.loadSelectedWordbook();
    expect(repository.requests, hasLength(2));
    repository.finish(1);
    expect(await retry, isTrue);
  });

  for (final nextIndex in [0, 1]) {
    test('selection generation $nextIndex rejects the old request', () async {
      final old = state.loadSelectedWordbook();
      await state.selectWordbook(repository.books[nextIndex]);
      final current = state.loadSelectedWordbook();
      expect(repository.requests, hasLength(2));
      repository.finish(0);
      expect(await old, isFalse);
      expect(state.words, isEmpty);
      final joined = state.loadSelectedWordbook();
      expect(repository.requests, hasLength(2));
      repository.finish(1);
      expect(await current, isTrue);
      expect(await joined, isTrue);
      expect(state.words.single.wordbookId, repository.books[nextIndex].id);
    });
  }

  test('dispose prevents a pending shared load from publishing', () async {
    final pending = state.loadSelectedWordbook();
    state.dispose();
    disposed = true;
    repository.finish(0);
    expect(await pending, isFalse);
    expect(state.words, isEmpty);
    expect(await state.loadSelectedWordbook(), isFalse);
    expect(repository.requests, hasLength(1));
  });

  test('busy notification reentry joins the registered request', () async {
    Future<bool>? nested;
    var entered = false;
    state.addListener(() {
      if (!entered) {
        entered = true;
        nested = state.loadSelectedWordbook();
      }
    });
    final outer = state.loadSelectedWordbook();
    expect(entered, isTrue);
    expect(repository.requests, hasLength(1));
    repository.finish(0);
    expect(await outer, isTrue);
    expect(await nested!, isTrue);
  });

  test('selection changed by a busy listener is not overwritten', () async {
    var switched = false;
    state.addListener(() {
      if (switched) return;
      switched = true;
      unawaited(state.selectWordbook(repository.books.last));
    });
    final old = state.loadSelectedWordbook();
    expect(state.selectedWordbook?.id, 72);
    expect(repository.requests, isEmpty);
    expect(await old, isFalse);
    final current = state.loadSelectedWordbook();
    expect(repository.requests.single.id, 72);
    repository.finish(0);
    expect(await current, isTrue);
  });
}

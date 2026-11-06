import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/indexed_word_entries.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/repositories/wordbook_repository.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_collection_worker.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'test_support/app_state_test_doubles.dart';
import 'test_support/practice_recovery_harness.dart';

class _CountingRepository extends DatabaseWordbookRepository {
  _CountingRepository(super.database, {this.memory = false});
  final bool memory;
  int pages = 0;
  @override
  String get databasePath => memory ? ':memory:' : super.databasePath;
  @override
  List<WordEntry> getWordsLiteByIds(int book, List<int> ids) {
    pages++;
    return super.getWordsLiteByIds(book, ids);
  }

  @override
  List<int> findWordIdsByCollectionKeys(
    int book,
    List<int> ids,
    Set<String> keys, {
    bool trackedHistory = false,
  }) => throw StateError('Synchronous collection matching must not run');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  setUp(() async {
    h = PracticeRecoveryHarness();
    await h.setUp();
    await h.state.init();
    await h.state.selectWordbook(
      h.database.getWordbooks().firstWhere(
        (b) => b.id == h.words.first.wordbookId,
      ),
    );
  });
  tearDown(() => h.tearDown());

  AppState withRepository(_CountingRepository repo) {
    final settings = SettingsService(h.database);
    return AppState(
      database: h.database,
      settings: settings,
      wordbookRepository: repo,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(h.database, settings: settings),
    );
  }

  test(
    'native small scope retains original objects and readonly lists',
    () async {
      final scope = h.state.words;
      h.state.taskWords.add(scope.first.collectionReferenceKey);
      h.state.favorites.addAll(scope.map((w) => w.collectionReferenceKey));
      final result = (await h.state.practiceCollectionsAsync())!;
      expect(result.isCurrent(), isTrue);
      expect(result.taskWords, [scope.first]);
      expect(identical(result.taskWords.first, scope.first), isTrue);
      expect(result.favoriteWords, scope);
      expect(() => result.favoriteWords.clear(), throwsUnsupportedError);
      h.state.favorites.clear();
      expect(result.isCurrent(), isFalse);
    },
  );

  test('in-place key changes reject pending work and allow retry', () async {
    h.state.favorites.add(h.words.first.collectionReferenceKey);
    final old = h.state.practiceCollectionsAsync();
    h.state.favorites.add(h.words.last.collectionReferenceKey);
    expect(await old, isNull);
    final current = (await h.state.practiceCollectionsAsync())!;
    expect(current.favoriteWords, hasLength(2));
    final beforeTask = h.state.practiceCollectionsAsync();
    h.state.taskWords.add(h.words.last.collectionReferenceKey);
    expect(await beforeTask, isNull);
    expect(current.isCurrent(), isFalse);
    expect(
      (await h.state.practiceCollectionsAsync())!.taskWords.single.word,
      'beta',
    );
  });

  test(
    'full snapshot preserves duplicate order and rejects missing or wrong owner',
    () async {
      final ids = [h.words.last.id!, h.words.first.id!, h.words.last.id!];
      Future<List<WordEntry>> load(List<int> ids, int book) =>
          loadPracticeCollectionSnapshot(
            databasePath: h.database.dbPath,
            wordbookId: book,
            orderedIds: ids,
          );
      final book = h.words.first.wordbookId;
      expect((await load(ids, book)).map((w) => w.id), ids);
      await expectLater(load(ids, book + 10000), throwsA(isA<StateError>()));
      await expectLater(
        load([...ids, 999999], book),
        throwsA(isA<StateError>()),
      );
      expect(
        (await load(ids, book)).map((w) => w.toJsonMap()),
        [h.words.last, h.words.first, h.words.last].map((w) => w.toJsonMap()),
      );
    },
  );

  test('full raw-content identity remains matched without a gloss', () async {
    await h.database.importWordbook(
      sourcePath: 'custom:raw-collection',
      name: 'Raw',
      entries: const [
        WordEntryPayload(
          word: 'raw-word',
          rawContent: 'Original full text',
          fields: [],
        ),
      ],
    );
    await h.state.selectWordbook(
      h.database.getWordbooks().firstWhere(
        (b) => b.path == 'custom:raw-collection',
      ),
    );
    final original = h.state.words.single;
    expect(original.rawContent, 'Original full text');
    h.state.favorites.add(original.collectionReferenceKey);
    final result = (await h.state.practiceCollectionsAsync())!;
    expect(identical(result.favoriteWords.single, original), isTrue);
    expect(result.favoriteWords.single.toJsonMap(), original.toJsonMap());
  });

  test(
    'same-book reload, changed owner and disposal reject old results',
    () async {
      final old = h.state.practiceCollectionsAsync();
      final reload = h.state.selectWordbook(h.state.selectedWordbook);
      expect(await old, isNull);
      await reload;
      await h.database.importWordbook(
        sourcePath: 'custom:other-collection',
        name: 'Other',
        entries: const [WordEntryPayload(word: 'other', fields: [])],
      );
      final next = h.database.getWordbooks().firstWhere(
        (b) => b.path == 'custom:other-collection',
      );
      final beforeSwitch = h.state.practiceCollectionsAsync();
      final switching = h.state.selectWordbook(next);
      expect(await beforeSwitch, isNull);
      await switching;
      expect((await h.state.practiceCollectionsAsync())!.wordbookId, next.id);
      await h.state.closePracticePersistence();
      final last = h.state.practiceCollectionsAsync();
      h.state.dispose();
      expect(await last, isNull);
      expect(await h.state.practiceCollectionsAsync(), isNull);
    },
  );

  test(
    'current SQL errors propagate; obsolete errors drop; retry succeeds',
    () async {
      await h.database.importWordbook(
        sourcePath: 'custom:error-collection',
        name: 'Errors',
        entries: [
          for (var i = 0; i < 2000; i++)
            WordEntryPayload(
              word: 'error$i',
              primaryGloss: 'meaning',
              fields: const [],
            ),
        ],
      );
      await h.state.selectWordbook(
        h.database.getWordbooks().firstWhere(
          (b) => b.path == 'custom:error-collection',
        ),
      );
      await h.state.loadSelectedWordbook();
      final first = h.state.words.first;
      h.state.favorites.add(first.collectionReferenceKey);
      h.sql.execute('ALTER TABLE words RENAME TO hidden_words');
      try {
        await expectLater(
          h.state.practiceCollectionsAsync(),
          throwsA(isA<SqliteException>()),
        );
        final old = h.state.practiceCollectionsAsync();
        h.state.taskWords.add(h.words.last.collectionReferenceKey);
        expect(await old, isNull);
      } finally {
        h.sql.execute('ALTER TABLE hidden_words RENAME TO words');
      }
      expect(
        (await h.state.practiceCollectionsAsync())!.favoriteWords.single.word,
        'error0',
      );
    },
  );

  test(
    'dense Indexed collections stay paged and snapshot full content',
    () async {
      await h.database.importWordbook(
        sourcePath: 'custom:dense-collection',
        name: 'Dense',
        entries: [
          for (var i = 0; i < 2000; i++)
            WordEntryPayload(
              word: 'dense$i',
              primaryGloss: 'Meaning $i',
              rawContent: 'Full detail $i',
              sortIndex: i,
              fields: const [],
            ),
        ],
      );
      final book = h.database.getWordbooks().firstWhere(
        (b) => b.path == 'custom:dense-collection',
      );
      final repo = _CountingRepository(h.database);
      final state = withRepository(repo);
      try {
        await state.selectWordbook(book);
        expect(await state.practiceCollectionsAsync(), isNull);
        await state.loadSelectedWordbook();
        final full = h.database.getWords(book.id, limit: -1);
        state.favorites.addAll(full.map((w) => w.collectionReferenceKey));
        state.taskWords.add(full.last.collectionReferenceKey);
        repo.pages = 0;
        final result = (await state.practiceCollectionsAsync())!;
        final favorites = result.favoriteWords as IndexedWordEntries;
        expect(favorites.orderedIds, full.map((w) => w.id));
        expect(repo.pages, 0);
        expect(favorites.retainedWordCount, 0);
        for (var index = 0; index < 2000; index += 100) {
          expect(favorites[index].id, full[index].id);
        }
        expect(repo.pages, 20);
        expect(favorites.retainedWordCount, lessThanOrEqualTo(240));
        final snapshot = await favorites.snapshot();
        expect(
          snapshot.map((w) => w.toJsonMap()).toList(),
          full.map((w) => w.toJsonMap()).toList(),
        );
        expect(repo.pages, 20);
        expect(result.taskWords.single.id, full.last.id);
        final selected = await result.loadFullIds!([
          full.last.id!,
          full.first.id!,
        ]);
        expect(
          selected.map((w) => w.toJsonMap()),
          [full.last, full.first].map((w) => w.toJsonMap()),
        );
      } finally {
        await state.closePracticePersistence();
        state.dispose();
      }
    },
  );

  test(
    'explicit memory path returns original rich entries without SQL matching',
    () async {
      final repo = _CountingRepository(h.database, memory: true);
      final state = withRepository(repo);
      try {
        await state.selectWordbook(h.state.selectedWordbook);
        state.taskWords.add(state.words.last.collectionReferenceKey);
        state.favorites.add(state.words.first.collectionReferenceKey);
        final result = (await state.practiceCollectionsAsync())!;
        expect(identical(result.taskWords.single, state.words.last), isTrue);
        expect(
          identical(result.favoriteWords.single, state.words.first),
          isTrue,
        );
        final old = state.practiceCollectionsAsync();
        state.favorites.clear();
        expect(await old, isNull);
        expect(repo.pages, 0);
      } finally {
        await state.closePracticePersistence();
        state.dispose();
      }
    },
  );
}

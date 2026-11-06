import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/practice_collection_entries.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/repositories/wordbook_repository.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_collections_gate.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'test_support/app_state_test_doubles.dart';
import 'test_support/practice_recovery_harness.dart';

class _GateAppState extends ChangeNotifier implements AppState {
  bool fail = false, current = true;
  int reads = 0;
  String language = 'en';
  @override
  String get uiLanguage => language;
  @override
  Future<PracticeCollectionEntries?> practiceCollectionsAsync() async {
    reads++;
    if (fail) throw StateError('injected read');
    return PracticeCollectionEntries(
      wordbookId: 1,
      taskWords: const [],
      favoriteWords: const [],
      isCurrent: () => current,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoSyncState extends RecoveryUiState {
  bool failFullSnapshot = false;
  final fullRequests = <List<int>>[];
  _NoSyncState(AppDatabaseService db, WordbookRepository repository)
    : super(
        database: db,
        wordbookRepository: repository,
        settings: SettingsService(db),
        playback: TrackingPlaybackService(),
        ambient: StubAmbientService(),
        asr: StubAsrService(),
        focusService: StubFocusService(db, settings: SettingsService(db)),
      );
  @override
  List<WordEntry> get practiceTaskEntries =>
      throw StateError('sync task getter');
  @override
  List<WordEntry> get practiceFavoriteEntries =>
      throw StateError('sync favorite getter');
  @override
  Future<PracticeCollectionEntries?> practiceCollectionsAsync() async {
    final result = await super.practiceCollectionsAsync();
    if (result == null || result.loadFullIds == null) return result;
    return PracticeCollectionEntries(
      wordbookId: result.wordbookId,
      taskWords: result.taskWords,
      favoriteWords: result.favoriteWords,
      isCurrent: result.isCurrent,
      loadFullIds: (ids) async {
        fullRequests.add(List.of(ids));
        if (failFullSnapshot) {
          throw StateError('injected full snapshot failure');
        }
        return result.loadFullIds!(ids);
      },
    );
  }
}

class _NoSyncHarness extends PracticeRecoveryHarness {
  late _CountingRepository repository;
  @override
  RecoveryUiState createState() =>
      _NoSyncState(database, repository = _CountingRepository(database));
}

class _CountingRepository extends DatabaseWordbookRepository {
  _CountingRepository(super.database);
  int pages = 0;
  @override
  List<WordEntry> getWordsLiteByIds(int bookId, List<int> ids) {
    pages++;
    return super.getWordsLiteByIds(bookId, ids);
  }
}

void main() {
  testWidgets('dense collection page decodes only bounded preview pages', (
    tester,
  ) async {
    final h = _NoSyncHarness();
    await tester.runAsync(() async {
      await h.setUp();
      addTearDown(h.tearDown);
      await h.database.importWordbook(
        sourcePath: 'custom:dense-page',
        name: 'Dense',
        entries: [
          for (var i = 0; i < 2000; i++)
            WordEntryPayload(
              word: 'dense$i',
              primaryGloss: 'meaning$i',
              rawContent: 'Full content $i',
              sortIndex: i,
              fields: const [],
            ),
        ],
      );
      final book = h.database.getWordbooks().firstWhere(
        (b) => b.path == 'custom:dense-page',
      );
      await h.state.selectWordbook(book);
      await h.state.loadSelectedWordbook();
      h.state.favorites.addAll(
        h.database
            .getWords(book.id, limit: -1)
            .map((w) => w.collectionReferenceKey),
      );
      h.state.updatePracticeRoundSettings(
        source: PracticeRoundSource.favorites,
        collapsed: false,
      );
      h.repository.pages = 0;
    });
    await h.mount(
      tester,
      const PracticePage(section: PracticeHubSection.freePractice),
    );
    expect(
      find.byKey(const ValueKey('practice-collections-ready')),
      findsOneWidget,
    );
    expect(h.repository.pages, lessThan(10));
    expect(tester.takeException(), isNull);
    final state = h.state as _NoSyncState;
    Future<void> start() async {
      await h.drive(
        tester,
        () => tester.scrollUntilVisible(
          find.text('Start this round'),
          300,
          scrollable: find.byType(Scrollable).first,
        ),
      );
      await h.tap(tester, find.text('Start this round'));
    }

    int cursor() => state.previewPracticeBatchStartIndex(
      cursorKey:
          'practice:round:favorites:wordbook:${state.selectedWordbook!.id}',
      sourceWords: state.words,
      startMode: PracticeRoundStartMode.resumeCursor,
    );
    state.failFullSnapshot = true;
    await start();
    expect(
      find.byKey(const ValueKey('practice-collections-error')),
      findsOneWidget,
    );
    expect(cursor(), 0);
    state.failFullSnapshot = false;
    await h.tap(tester, find.text('Retry'));
    await start();
    final session = tester.widget<PracticeSessionPage>(
      find.byType(PracticeSessionPage),
    );
    expect(state.fullRequests, hasLength(2));
    expect(state.fullRequests.first, state.fullRequests.last);
    expect(
      state.fullRequests.last,
      hasLength(state.practiceRoundSettings.roundSize),
    );
    expect(session.words.first.rawContent, 'Full content 0');
    expect(cursor(), state.practiceRoundSettings.roundSize);
    expect(tester.takeException(), isNull);
    await h.disposeUi(tester);
  });
  for (final language in AppI18n.supportedLanguages) {
    testWidgets(
      'loading and error fit $language landscape keyboard and 2x text',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(800, 375);
        tester.view.viewInsets = const FakeViewPadding(bottom: 180);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetViewInsets);
        final state = _GateAppState()..language = language;
        addTearDown(state.dispose);
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: Scaffold(
              appBar: AppBar(),
              body: PracticeCollectionsGate(
                state: state,
                builder: (_, _) => const Text('Ready'),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        state.fail = true;
        state.current = false;
        state.notifyListeners();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('practice-collections-error')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        final retry = find.text(AppI18n(language).t('practice.recovery.retry'));
        await tester.ensureVisible(retry);
        expect(
          tester.getSize(find.byType(FilledButton)).height,
          greaterThanOrEqualTo(48),
        );
        state.fail = false;
        state.current = true;
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(find.text('Ready'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'invalidated content is retained without rebuilding stale collections',
    (tester) async {
      final state = _GateAppState();
      addTearDown(state.dispose);
      var builds = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PracticeCollectionsGate(
              state: state,
              builder: (context, entries) {
                expect(entries.isCurrent(), isTrue);
                builds++;
                return const ExpansionTile(
                  title: Text('Details'),
                  children: [Text('Expanded')],
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
      expect(find.text('Expanded'), findsOneWidget);
      final before = builds;
      state.current = false;
      state.notifyListeners();
      await tester.pump(Duration.zero);
      expect(builds, before);
      expect(find.text('Expanded'), findsNothing);
      state.current = true;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Expanded'), findsOneWidget);
    },
  );
  Widget gate(
    _GateAppState state,
    Future<void> Function() action, {
    bool visible = true,
  }) => MaterialApp(
    home: Scaffold(
      body: TickerMode(
        enabled: visible,
        child: PracticeCollectionsGate(
          state: state,
          builder: (context, data) => TextButton(
            onPressed: () => PracticeCollectionsScope.of(context)!.run(action),
            child: const Text('Launch'),
          ),
        ),
      ),
    ),
  );

  testWidgets('read failure displays retry and successful content', (
    tester,
  ) async {
    final state = _GateAppState()..fail = true;
    addTearDown(state.dispose);
    await tester.pumpWidget(gate(state, () async {}));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('practice-collections-error')),
      findsOneWidget,
    );
    state.fail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Launch'), findsOneWidget);
    expect(state.reads, 2);
  });
  testWidgets(
    'hidden pages do not read; stale clicks refresh without launching',
    (tester) async {
      final state = _GateAppState();
      var launches = 0;
      addTearDown(state.dispose);
      Future<void> launch() async {
        launches++;
      }

      await tester.pumpWidget(gate(state, launch, visible: false));
      await tester.pump(const Duration(seconds: 2));
      expect(state.reads, 0);
      await tester.pumpWidget(gate(state, launch));
      await tester.pumpAndSettle();
      state.current = false;
      await tester.tap(find.text('Launch'));
      expect(launches, 0);
      state.current = true;
      await tester.pumpAndSettle();
      await tester.tap(find.text('Launch'));
      await tester.pumpAndSettle();
      expect(launches, 1);
    },
  );
  testWidgets(
    'launch preparation keeps callback context mounted and exposes errors',
    (tester) async {
      final state = _GateAppState();
      final pending = Completer<void>();
      addTearDown(state.dispose);
      var finished = false;
      await tester.pumpWidget(
        gate(state, () async {
          await pending.future;
          finished = true;
          throw StateError('prepare failed');
        }),
      );
      await tester.pumpAndSettle();
      final before = tester.element(find.text('Launch'));
      await tester.tap(find.text('Launch'));
      await tester.pump();
      expect(before.mounted, isTrue);
      expect(finished, isFalse);
      pending.complete();
      await tester.pumpAndSettle();
      expect(finished, isTrue);
      expect(
        find.byKey(const ValueKey('practice-collections-error')),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'free page and task round never invoke synchronous collection getters',
    (tester) async {
      final h = _NoSyncHarness();
      await tester.runAsync(() async {
        await h.setUp();
        h.state.setUiLanguage('en');
        addTearDown(h.tearDown);
        await h.state.selectWordbook(
          h.database.getWordbooks().firstWhere(
            (b) => b.id == h.words.first.wordbookId,
          ),
        );
      });
      h.state.taskWords.add(h.words.first.collectionReferenceKey);
      h.state.favorites.add(h.words.last.collectionReferenceKey);
      h.state.updatePracticeRoundSettings(
        source: PracticeRoundSource.taskWords,
        collapsed: false,
      );
      await h.mount(
        tester,
        const PracticePage(section: PracticeHubSection.freePractice),
      );
      expect(
        find.byKey(const ValueKey('practice-collections-ready')),
        findsOneWidget,
      );
      await h.drive(
        tester,
        () => tester.scrollUntilVisible(
          find.text('Start this round'),
          300,
          scrollable: find.byType(Scrollable).first,
        ),
      );
      await h.tap(tester, find.text('Start this round'));
      expect(find.byType(PracticeSessionPage), findsOneWidget);
      final session = tester.widget<PracticeSessionPage>(
        find.byType(PracticeSessionPage),
      );
      expect(session.words.map((w) => w.id), [h.words.first.id]);
      expect(tester.takeException(), isNull);
      await h.disposeUi(tester);
    },
  );
}

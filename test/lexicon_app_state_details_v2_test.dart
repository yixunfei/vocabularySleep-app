import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/play_config.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_user_store_v2.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/playback_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_detail_page.dart';
import 'package:vocabulary_sleep_app/src/ui/theme/app_theme.dart';

import 'support/lexicon_package_fixture.dart';
import 'test_support/app_state_test_doubles.dart';

class _DelayedRepository extends LexiconWordbookRepositoryV2 {
  _DelayedRepository(super.catalog, {required super.presentation});
  final gates = <int, Completer<void>>{};
  var reads = 0;
  final failures = <int>{};
  @override
  Future<WordEntry?> hydrateWordEntry(WordEntry entry) async {
    reads++;
    await gates[entry.id]?.future;
    if (failures.contains(entry.id)) {
      throw StateError('Injected detail failure');
    }
    return await super.hydrateWordEntry(entry);
  }
}

class _Playback extends TrackingPlaybackService {
  WordResolveCallback? resolver;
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
    resolver = resolveWord;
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
  late Directory root;
  late AppDatabaseService app;
  late LexiconApplicationCatalogV2 catalog;
  late LexiconPackageFixture fixture;
  late _DelayedRepository repo;
  late AppState state;
  late _Playback playback;
  late List<WordEntry> words;
  var language = 'en';
  setUp(() async {
    root = await Directory.systemTemp.createTemp('lexicon-app-details-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => root.path);
    AppLogService.instance.resetForTest();
    app = await AppDatabaseService.createIsolated(
      p.join(root.path, 'app.sqlite'),
    );
    catalog = await LexiconApplicationCatalogV2.open(
      app,
      p.join(root.path, 'content'),
    );
    fixture = await LexiconPackageFixture.create(p.join(root.path, 'source'));
    final entry = fixture.entries.single;
    (entry['extensions']['source'] as Map)['notes'] = {
      'story': 'Canonical story for a gift.',
    };
    (entry['extensions']['source'] as Map)['fields'] = [
      {'key': 'details_fixture', 'value': 'custom value'},
    ];
    entry['revision'] = lexiconContentRevisionV2(entry);
    final repeated = {
      ...fixture.items.single,
      'item_id': '44444444-4444-4444-8444-444444444444',
      'ordinal': 2,
    };
    fixture.items.add(repeated);
    final db = sqlite3.open(p.join(fixture.root.path, 'content.sqlite'));
    db.execute('UPDATE entries SET revision=?,detail=?', [
      entry['revision'],
      jsonEncode({
        for (final key in ['senses', 'extensions']) key: entry[key],
      }),
    ]);
    db.execute('INSERT INTO book_items VALUES (?,?,?,?,?)', [
      repeated['item_id'],
      repeated['book_id'],
      repeated['entry_id'],
      2,
      jsonEncode(repeated['source_ref']),
    ]);
    db.dispose();
    fixture.manifest['items'] = 2;
    await fixture.writeShard('entries', fixture.entries);
    await fixture.writeShard('items', fixture.items);
    await fixture.resignDatabase();
    final book = await catalog.installNewBook(
      fixture.root.path,
      name: 'Fixture',
      glossLanguage: 'zh',
    );
    language = 'en';
    repo = _DelayedRepository(
      catalog,
      presentation: () {
        final captured = language;
        return LexiconPresentationV2(
          revision: captured,
          fieldLabel: (key) => '$captured:$key',
        );
      },
    );
    final settings = SettingsService(app);
    playback = _Playback();
    state = AppState(
      database: app,
      settings: settings,
      wordbookRepository: repo,
      playback: playback,
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(app, settings: settings),
    );
    words = app.getWordsLite(book);
    // Start the real isolate outside WidgetTester's fake clock. The AppState
    // cache remains empty, and its controllable gate still drives loading UI.
    await catalog.hydrate(words.first, fieldLabel: (key) => key);
  });
  tearDown(() async {
    for (final gate in repo.gates.values) {
      if (!gate.isCompleted) gate.complete();
    }
    await state.closePracticePersistence();
    state.dispose();
    await catalog.close();
    app.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  void overlay(String story, {int version = 0}) {
    LexiconUserStoreV2(app.isolatedConnection).saveOverlay(
      studyId: words.first.entryUid!,
      base: LexiconEntryV2.fromJson(fixture.entries.single),
      operations: [
        LexiconOverlayOp.set(['extensions', 'source', 'notes', 'story'], story),
      ],
      expectedVersion: version,
      eventId: 'story-$version',
    );
  }

  test(
    'AppState task and favorite scopes retain original IDs and canonical details',
    () async {
      await state.init();
      final task = app.getSpecialWordbook('task')!;
      final favorites = app.getSpecialWordbook('favorites')!;
      final source = await state.wordDetailsForEntry(words.first);
      await state.toggleTaskWord(source);
      await state.toggleFavorite(source);
      expect(app.getWords(task.id).single.id, source.id);
      expect(app.getWords(favorites.id).single.id, source.id);
      await state.selectWordbook(app.getSpecialWordbook('task')!);
      expect(state.currentWord!.id, source.id);
      expect(state.currentWord!.wordbookId, source.wordbookId);
      expect(
        state.currentWord!.fields.any((field) => field.key == 'story'),
        true,
      );
      await state.toggleTaskWord(state.currentWord!);
      expect(app.getWords(task.id), isEmpty);
      expect(app.getWords(source.wordbookId), hasLength(2));
      expect(app.getWords(favorites.id).single.id, source.id);
      await state.selectWordbook(app.getSpecialWordbook('favorites')!);
      await state.toggleFavorite(state.currentWord!);
      expect(app.getWords(favorites.id), isEmpty);
      expect(
        app.isolatedConnection.select('SELECT * FROM words'),
        hasLength(2),
      );
    },
  );

  void settleWidgetIo(WidgetTester tester) {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() async {
      // Flush real I/O while the widget clock can still advance callbacks.
      var done = false;
      Object? failure;
      await tester.runAsync(() async {
        Future.wait([
          catalog.close(),
          AppLogService.instance.flushForTest(),
        ]).then(
          (_) => done = true,
          onError: (Object e) {
            failure = e;
            done = true;
          },
        );
      });
      for (var i = 0; i < 200 && !done; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      expect(failure, isNull);
      expect(done, isTrue, reason: 'real worker and log I/O must settle');
    });
  }

  test(
    'small book details hydrate without eager loading and deduplicate pending reads',
    () async {
      repo.gates[words.first.id!] = Completer<void>();
      final one = state.wordDetailsForEntry(words.first);
      final two = state.wordDetailsForEntry(words.first);
      expect(identical(one, two), isTrue);
      expect(repo.reads, 1);
      repo.gates[words.first.id!]!.complete();
      final details = await one;
      expect(details.fields.any((f) => f.key == 'story'), isTrue);
      expect(
        details.fields.firstWhere((f) => f.key == 'story').value.toString(),
        contains('Canonical story'),
      );
      expect(
        identical(state.wordDetailsForEntry(words.first), details),
        isTrue,
      );
      expect(
        app.isolatedConnection.select('SELECT * FROM word_fields'),
        isEmpty,
      );
    },
  );

  test(
    'overlay and presentation revision invalidate cached details independently',
    () async {
      final before = await state.wordDetailsForEntry(words.first);
      overlay('User story');
      final edited = await state.wordDetailsForEntry(words.first);
      expect(identical(before, edited), isFalse);
      expect(
        edited.fields.firstWhere((f) => f.key == 'story').value.toString(),
        contains('User story'),
      );
      expect(
        (await state.wordDetailsForEntry(
          words.last,
        )).fields.firstWhere((f) => f.key == 'story').value.toString(),
        contains('Canonical story'),
      );
      language = 'ja';
      final translated = await state.wordDetailsForEntry(words.first);
      expect(
        translated.fields.firstWhere((f) => f.key == 'details_fixture').label,
        'ja:details_fixture',
      );
      expect(translated.id, before.id);
    },
  );

  test(
    'stale identity is rejected instead of resolving an unrelated occurrence',
    () async {
      await expectLater(
        state.wordDetailsForEntry(
          words.first.copyWith(entryUid: words.last.entryUid),
        ),
        throwsStateError,
      );
      expect(repo.reads, 0);
    },
  );

  test(
    'revision change during an await rejects stale response and allows retry',
    () async {
      repo.gates[words.first.id!] = Completer<void>();
      final pending = state.wordDetailsForEntry(words.first);
      final failed = expectLater(pending, throwsStateError);
      overlay('Changed while loading');
      repo.gates[words.first.id!]!.complete();
      await failed;
      expect(
        (await state.wordDetailsForEntry(
          words.first,
        )).fields.firstWhere((f) => f.key == 'story').value.toString(),
        contains('Changed while loading'),
      );
    },
  );

  test(
    'newer explicit word selection wins when earlier details arrive last',
    () async {
      repo.gates[words.first.id!] = Completer<void>();
      final old = state.selectWordEntry(words.first);
      await state.selectWordEntry(words.last);
      expect(state.currentWord!.entryUid, words.last.entryUid);
      repo.gates[words.first.id!]!.complete();
      await old;
      expect(state.currentWord!.entryUid, words.last.entryUid);
    },
  );

  test(
    'AppState playback resolver awaits canonical details through repository',
    () async {
      await state.init();
      await state.selectWordbook(
        app.getWordbooks().firstWhere((b) => b.id == words.first.wordbookId),
      );
      expect(state.currentWord!.fields.any((f) => f.key == 'story'), isTrue);
      await state.preparePlay();
      expect(playback.resolver, isNotNull);
      final resolved = await playback.resolver!(0, words.first);
      expect(
        resolved.fields.firstWhere((f) => f.key == 'story').value.toString(),
        contains('Canonical story'),
      );
      expect(resolved.entryUid, words.first.entryUid);
    },
  );

  test(
    'rapid study cursor changes coalesce around the latest occurrence',
    () async {
      await state.init();
      await state.selectWordbook(
        app.getWordbooks().firstWhere((b) => b.id == words.first.wordbookId),
      );
      repo.gates[words.last.id!] = Completer<void>();
      state.selectWordIndex(1);
      state.selectWordIndex(0);
      state.selectWordIndex(1);
      repo.gates[words.last.id!]!.complete();
      await state.wordDetailsForEntry(words.last);
      await Future<void>.delayed(Duration.zero);
      expect(state.currentWord!.entryUid, words.last.entryUid);
      expect(state.currentWord!.fields.any((f) => f.key == 'story'), isTrue);
      expect(repo.reads, 2);
    },
  );

  test(
    'disposed state rejects in-flight details without caching or notifying',
    () async {
      repo.gates[words.first.id!] = Completer<void>();
      final pending = state.wordDetailsForEntry(words.first);
      final failed = expectLater(pending, throwsStateError);
      state.dispose();
      repo.gates[words.first.id!]!.complete();
      await failed;
    },
  );

  testWidgets('failed canonical details show localized retry and recover', (
    tester,
  ) async {
    settleWidgetIo(tester);
    await tester.runAsync(() => AppI18nCatalog.loadFromAssets());
    repo.failures.add(words.first.id!);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appStateProvider.overrideWith((ref) => state)],
        child: MaterialApp(
          theme: buildAppTheme(state.config.appearance),
          home: WordDetailPage(
            initialWord: words.first,
            lockToInitialEntry: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final i18n = AppI18n(state.uiLanguage);
    expect(find.text(i18n.t('wordbook.details.load_failed')), findsOneWidget);
    expect(find.textContaining('Canonical story'), findsNothing);
    repo.failures.clear();
    await tester.tap(find.text(i18n.t('app.bootstrap.retry')));
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (find.textContaining('Canonical story').evaluate().isNotEmpty) break;
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('Canonical story'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'detail page shows pending then canonical fields for a locked occurrence',
    (tester) async {
      settleWidgetIo(tester);
      await tester.runAsync(() => AppI18nCatalog.loadFromAssets());
      repo.gates[words.first.id!] = Completer<void>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appStateProvider.overrideWith((ref) => state)],
          child: MaterialApp(
            theme: buildAppTheme(state.config.appearance),
            home: WordDetailPage(
              initialWord: words.first,
              lockToInitialEntry: true,
            ),
          ),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      repo.gates[words.first.id!]!.complete();
      for (
        var i = 0;
        i < 100 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining('Canonical story'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

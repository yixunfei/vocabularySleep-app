import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/app/app_root.dart';
import 'package:vocabulary_sleep_app/src/core/module_system/module_id.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/app_home_tab.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_study_controller.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/secure_key_value_store.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_study_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_session_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/study_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_create_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_selection_page.dart';

import 'support/lexicon_runtime_session.dart';
import 'support/practice_process_sandbox.dart';
import 'support/reading_round_fixture.dart';

const _title = 'After the water rose';
const _endpoint = 'https://reading-fixture.invalid/v1/chat/completions';
const _model = 'round-reading-fixture';
const _evidence =
    'A flood damaged the river bank, so the bank lent money to repair it.';
const _targetAsk = 'Which place needed repairs?';
const _interruptionBook = 'Reading interruption import';
typedef _HeldGeneration = ({
  Completer<void> release,
  Completer<void> delivered,
});

final _expectedRequest = {
  'version': 1,
  'language': 'en',
  'translationLanguage': 'en',
  'genre': 'story',
  'level': 'basic',
  'length': 'brief',
  'targets': [
    for (final (index, item) in readingRoundBanks.indexed)
      {'id': index, 'word': item.word, 'meaning': item.gloss},
  ],
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final scenario in ['ordinary', 'fixed']) {
    testWidgets('$scenario round survives an offline application restart', (
      tester,
    ) async {
      final parent = PracticeProcessSandbox.open().root;
      final phase = Platform.isAndroid
          ? File(p.join(parent.path, 'reading-phase')).readAsStringSync().trim()
          : practiceProcessSetting('PRACTICE_PROCESS_TEST_PHASE');
      expect(phase, anyOf('save', 'reopen'));
      final saving = phase == 'save';
      final root = Directory(p.join(parent.path, scenario));
      if (saving) {
        expect(root.existsSync(), isFalse);
        root.createSync();
        File(p.join(root.path, '.practice-process-test')).createSync();
      }
      final sandbox = PracticeProcessSandbox.openAt(parent.path, root.path);
      final report = File(p.join(root.path, '$phase.json'));
      expect(report.existsSync(), isFalse);
      final original = saving
          ? null
          : jsonDecode(File(p.join(root.path, 'save.json')).readAsStringSync())
                as Map;
      final evidence = await _runApp(
        tester,
        sandbox,
        scenario == 'fixed',
        original,
      );
      report.writeAsStringSync(
        jsonEncode({
          'scenario': scenario,
          'phase': phase,
          'pid': pid,
          ...evidence,
        }),
        flush: true,
      );
    });
  }
}

Future<Map<String, Object?>> _runApp(
  WidgetTester tester,
  PracticeProcessSandbox sandbox,
  bool fixed,
  Map? original,
) async {
  final previousPath = PathProviderPlatform.instance;
  final previousStorage = FlutterSecureStoragePlatform.instance;
  final previousNetwork = HttpOverrides.current;
  PathProviderPlatform.instance = sandbox;
  FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
  HttpOverrides.global = OfflineProcessHttpOverrides();
  addTearDown(() {
    PathProviderPlatform.instance = previousPath;
    FlutterSecureStoragePlatform.instance = previousStorage;
    HttpOverrides.global = previousNetwork;
  });
  if (!Platform.isAndroid) {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  final offline = HttpClient();
  try {
    await expectLater(
      offline.getUrl(Uri.parse('http://127.0.0.1:9')),
      throwsA(
        isA<SocketException>().having(
          (error) => error.message,
          'message',
          'Isolated integration test is offline',
        ),
      ),
    );
  } finally {
    offline.close(force: true);
  }
  await AppI18nCatalog.loadFromAssets();
  await sandbox.getApplicationSupportPath();
  final runtime = fixed
      ? await LexiconRuntimeSession.open(sandbox.root.path)
      : null;
  final database =
      runtime?.database ??
      (original == null
          ? await AppDatabaseService.createIsolated(sandbox.databasePath)
          : await AppDatabaseService.openIsolated(sandbox.databasePath));
  final words = original == null
      ? await importReadingRound(database, sandbox, runtime)
      : null;
  final repository = runtime == null
      ? null
      : LexiconWordbookRepositoryV2(
          runtime.catalog,
          presentation: () =>
              LexiconPresentationV2(revision: 'en', fieldLabel: (key) => key),
        );
  final app = AppDependencies.create(
    database: database,
    wordbookRepositoryBuilder: repository == null ? null : (_) => repository,
  );
  final requests = <Map<String, Object?>>[];
  final held = List<_HeldGeneration>.generate(
    2,
    (_) => (release: Completer<void>(), delivered: Completer<void>()),
  );
  final ai = AiStudyController(
    settings: app.settings,
    secureStore: FlutterSecureKeyValueStore(),
    clientFactory: () => MockClient((request) async {
      expect(
        original,
        isNull,
        reason: 'offline restart attempted to use online generation',
      );
      final response = _mockCompletion(request, requests);
      final index = requests.length - 1;
      if (index < held.length) {
        await held[index].release.future;
        held[index].delivered.complete();
      }
      return response;
    }),
  );
  try {
    final state = app.appState;
    if (original == null) {
      app.settings
        ..saveUiLanguage('en')
        ..saveStartupPage(AppHomeTab.study)
        ..saveFirstRunSetupCompleted(true)
        ..saveStartupTodoPromptEnabled(false)
        ..saveRemoteResourcePrewarmCompleted(true)
        ..saveWeatherEnabled(false);
      await ai.save(
        enabled: true,
        endpoint: _endpoint,
        model: _model,
        apiKey: 'isolated-test-token',
      );
    } else {
      expect(pid, isNot(original['pid']));
      expect(ai.isEnabled, isFalse);
      expect(await ai.hasApiKey(), isFalse);
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: app.riverpodOverrides,
        child: ProviderScope(
          overrides: [aiStudyProvider.overrideWithValue(ai)],
          child: app.wrapWithProviders(const VocabularySleepApp()),
        ),
      ),
    );
    await _waitFor(
      tester,
      () => state.initialized && find.byType(AppShell).evaluate().isNotEmpty,
      'native app startup',
    );
    expect(state.supportsPinnedPracticeContent, fixed);
    final media = MediaQuery.of(tester.element(find.byType(AppShell)));
    final scaledText = media.textScaler.scale(16);
    expect(media.size.width, closeTo(375, 1));
    expect(media.size.height, closeTo(667, 1));
    if (Platform.isAndroid) {
      expect(scaledText, closeTo(22.4, 0.1));
    }
    final environment = {
      'platform': Platform.operatingSystem,
      'viewport': {'widthDp': media.size.width, 'heightDp': media.size.height},
      'scaledText16': scaledText,
    };

    if (original == null) {
      await state.selectWordbook(database.getSpecialWordbook('favorites')!);
      expect(state.words, isEmpty);
      final result = await finishReadingRound(state, database, words!);
      final ledger = _ledger(sandbox.databasePath);
      expect(ledger['receiptsCount'], 4);
      final interruptions = await _generateFromResult(
        tester,
        state,
        sandbox,
        result,
        requests,
        held,
      );
      final saved = _checkSaved(state, fixed);
      expect(_ledger(sandbox.databasePath), ledger);
      await ai.save(
        enabled: false,
        endpoint: _endpoint,
        model: _model,
        apiKey: '',
      );
      return {
        ...environment,
        'request': requests.last,
        'generationInterruptions': interruptions,
        'ledger': ledger,
        ..._summary(saved),
      };
    }
    final ledger = _ledger(sandbox.databasePath);
    expect(ledger, original['ledger']);
    final restored = _checkSaved(state, fixed);
    expect(_summary(restored), {
      for (final key in _summary(restored).keys) key: original[key],
    });
    final reopened = await _resumeAndPractice(
      tester,
      state,
      repository,
      restored,
    );
    expect(_ledger(sandbox.databasePath), ledger);
    expect(requests, isEmpty);
    return {
      ...environment,
      'ledger': ledger,
      ...reopened,
      ..._summary(restored),
    };
  } finally {
    for (final request in held) {
      if (!request.release.isCompleted) request.release.complete();
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await app.appState.closePracticePersistence();
    await runtime?.catalog.close();
    app.appState.dispose();
    app.aiAssistantGateway.dispose();
    ai.dispose();
  }
}

http.Response _mockCompletion(
  http.Request request,
  List<Map<String, Object?>> requests,
) {
  expect(request.method, 'POST');
  expect(request.url.toString(), _endpoint);
  final envelope = jsonDecode(request.body) as Map;
  expect(envelope['model'], _model);
  expect(envelope['max_completion_tokens'], 1600);
  final prompt = (envelope['messages'] as List).last['content'] as String;
  final payload = (jsonDecode(prompt.split('\n').last) as Map)
      .cast<String, Object?>();
  expect(payload, _expectedRequest);
  for (final value in [
    readingRoundId,
    for (final row in readingRoundBanks) row.source,
  ]) {
    expect(prompt, isNot(contains(value)));
  }
  requests.add(payload);
  return http.Response(
    jsonEncode({
      'choices': [
        {
          'message': {
            'content': jsonEncode({
              'version': 1,
              'title': _title,
              'paragraphs': [
                {
                  'spans': [
                    {
                      'text':
                          'Early one morning the water rose beside the village. Surveyors walked along the river to learn whether the road and the houses were at risk. Residents sent their photographs to the town office.',
                    },
                  ],
                },
                {
                  'spans': [
                    {'text': 'A '},
                    {'text': 'flood', 'target': 2},
                    {'text': ' damaged the river '},
                    {'text': 'bank', 'target': 0},
                    {'text': ', so the '},
                    {'text': 'bank', 'target': 1},
                    {'text': ' lent money to repair it.'},
                  ],
                },
                {
                  'spans': [
                    {
                      'text':
                          'One engineer put up signs where the path was unsafe. The crew waited for the water to fall before carrying the heavy equipment down to the path. The following morning they put fresh stones beside the path. When the work was finished, the town opened the footpath again.',
                    },
                  ],
                },
              ],
              'questions': [
                {
                  'prompt': _targetAsk,
                  'answer': 'The river bank.',
                  'evidence': 1,
                },
              ],
            }),
          },
        },
      ],
    }),
    200,
  );
}

Future<Map<String, Object?>> _generateFromResult(
  WidgetTester tester,
  AppState state,
  PracticeProcessSandbox sandbox,
  Widget result,
  List<Map<String, Object?>> requests,
  List<_HeldGeneration> held,
) async {
  unawaited(
    Navigator.of(
      tester.element(find.byType(AppShell)),
    ).push<void>(MaterialPageRoute(builder: (_) => result)),
  );
  await _tap(
    tester,
    find.text('Read a passage with this round’s words'),
    within: PracticeSessionPage,
  );
  expect(find.text('Answered this round · 3 words'), findsOneWidget);
  for (final item in readingRoundBanks) {
    final tile = find.ancestor(
      of: find.textContaining(item.source),
      matching: find.widgetWithText(ListTile, item.word),
    );
    await _tap(tester, tile, within: ReadingSelectionPage);
  }
  await _tap(
    tester,
    find.text('Next · 3 words selected'),
    within: ReadingSelectionPage,
  );
  final generate = find.widgetWithText(FilledButton, 'Generate this passage');
  await _tap(tester, generate, within: ReadingCreatePage);
  expect(requests, isEmpty);
  final dialog = find.byType(AlertDialog);
  expect(
    find.descendant(of: dialog, matching: find.text('Story · Basic · Brief')),
    findsOneWidget,
  );
  for (final item in readingRoundBanks) {
    expect(
      find.descendant(
        of: dialog,
        matching: find.text('${item.word}\n${item.gloss}'),
      ),
      findsOneWidget,
    );
  }
  final interruptions = await _exerciseGenerationInterruptions(
    tester,
    state,
    sandbox,
    requests,
    held,
  );
  await _tap(tester, find.text('Open the reader'), within: ReadingCreatePage);
  expect(requests, List.filled(3, _expectedRequest));
  await _tap(
    tester,
    find.text('Save to my library'),
    within: ReadingReaderPage,
  );
  await _tap(tester, find.text('Target words'), within: ReadingReaderPage);
  await _tap(
    tester,
    find.widgetWithText(ListTile, 'bank').last,
    within: ReadingReaderPage,
  );
  expect(
    find.text(readingRoundBanks[1].gloss, findRichText: true),
    findsOneWidget,
  );
  await _tap(tester, find.text('Mark as unfamiliar'), within: BottomSheet);
  await _tap(
    tester,
    find.text('Reading self-check'),
    within: ReadingReaderPage,
  );
  expect(find.text(_targetAsk), findsOneWidget);
  await _tap(tester, find.text('Reveal answer'), within: ReadingReaderPage);
  await _tap(
    tester,
    find.text('Go to the passage evidence'),
    within: ReadingReaderPage,
  );
  await tester.binding.handlePopRoute();
  await _waitFor(
    tester,
    () => find.byType(ReadingReaderPage).evaluate().isEmpty,
    'leave saved reader',
  );
  return interruptions;
}

Future<Map<String, Object?>> _exerciseGenerationInterruptions(
  WidgetTester tester,
  AppState state,
  PracticeProcessSandbox sandbox,
  List<Map<String, Object?>> requests,
  List<_HeldGeneration> held,
) async {
  final generate = find.widgetWithText(FilledButton, 'Generate this passage');
  final confirm = find.descendant(
    of: find.byType(AlertDialog),
    matching: generate,
  );
  final reader = find.byType(ReadingCreatePage);
  final store = state.readingLibrary;
  final initial = store.loadDraft()!;

  Future<void> sendHeld(int count) async {
    await _tap(tester, confirm, within: AlertDialog, settle: false);
    await _waitFor(
      tester,
      () => requests.length == count,
      'sent generation $count',
    );
    expect(
      find.descendant(of: reader, matching: find.text('Cancel')),
      findsOneWidget,
    );
    expect(held[count - 1].delivered.isCompleted, isFalse);
  }

  Future<void> deliverStale(int index) async {
    held[index].release.complete();
    await held[index].delivered.future.timeout(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(store.loadDraft(), initial);
    expect(store.list(), isEmpty);
  }

  final csv = File(p.join(sandbox.root.path, 'reading-interruption.csv'));
  await csv.writeAsString('word,meaning\nconcourse,station hall\n');
  await sendHeld(1);
  final importing = state.importWordbookFile(csv.path, _interruptionBook);
  expect(state.wordbookImportActive, isTrue);
  await importing;
  expect(state.wordbookImportActive, isFalse);
  final book = state.wordbooks.singleWhere(
    (book) => book.name == _interruptionBook,
  );
  expect(book.wordCount, 1);
  await deliverStale(0);
  expect(requests, hasLength(1));

  await _tap(tester, generate, within: ReadingCreatePage);
  await sendHeld(2);
  await tester.binding.handlePopRoute();
  await deliverStale(1);
  expect(reader, findsNothing);
  expect(find.byType(PracticeSessionPage), findsOneWidget);
  expect(requests, hasLength(2));
  await tester.binding.handlePopRoute();
  await _tap(tester, find.text('My reading materials'), within: StudyPage);
  await _tap(tester, find.text('Continue editing the draft'));
  expect(store.loadDraft(), initial);
  expect(requests, hasLength(2));
  await _tap(tester, generate, within: ReadingCreatePage);
  expect(requests, hasLength(2));
  await _tap(tester, confirm, within: AlertDialog);
  return {
    'draftId': initial.version.id,
    'draftRevisionBeforeRetry': initial.version.revision,
    'importedWordbookId': book.id,
    'importedWordbookName': book.name,
    'discardedReplies': 2,
    'confirmedRequests': requests.length,
  };
}

SavedReading _checkSaved(AppState state, bool fixed) {
  final store = state.readingLibrary;
  final saved = store.load(store.list().single.id)!;
  expect(saved.title, _title);
  expect(saved.progress.paragraph, 1);
  expect(saved.progress.unfamiliar, {1});
  expect(saved.progress.answers, {0});
  expect(saved.material.coveredTargets, {0, 1, 2});
  expect(
    saved.material.targets.map((item) => item.language),
    List.filled(3, fixed ? 'en' : 'und'),
  );
  expect(
    saved.material.targets.map(
      (item) => (source: item.sourceName, word: item.word, gloss: item.meaning),
    ),
    readingRoundBanks,
  );
  expect(
    saved.material.targets.map((item) => item.pinned?.position),
    fixed ? [1, 2, 3] : [null, null, null],
  );
  return saved;
}

Future<Map<String, Object?>> _resumeAndPractice(
  WidgetTester tester,
  AppState state,
  LexiconWordbookRepositoryV2? repository,
  SavedReading restored,
) async {
  await _tap(tester, find.text('My reading materials'), within: StudyPage);
  await _tap(tester, find.text('Continue reading $_title'));
  final anchor = find.byWidgetPredicate(
    (widget) => widget is EditableText && widget.controller.text == _evidence,
  );
  await _waitFor(
    tester,
    () => anchor.hitTestable().evaluate().isNotEmpty,
    'reopened evidence paragraph',
  );
  expect(tester.getTopLeft(anchor).dy, inInclusiveRange(0, 175));
  final store = state.readingLibrary;
  final resumeProgress = store.load(restored.material.id)!.progress;
  state.setModuleEnabled(ModuleIds.studyReading, false);
  await tester.pumpAndSettle();
  expect(anchor, findsNothing);
  expect(
    store.load(restored.material.id)!.progress.encode(),
    resumeProgress.encode(),
  );
  state.setModuleEnabled(ModuleIds.studyReading, true);
  await _waitFor(
    tester,
    () => anchor.hitTestable().evaluate().isNotEmpty,
    'evidence paragraph after re-enabling reading',
  );
  final resumedTop = tester.getTopLeft(anchor).dy;
  expect(resumedTop, inInclusiveRange(0, 175));
  expect(
    store.load(restored.material.id)!.progress.encode(),
    resumeProgress.encode(),
  );

  await _tap(tester, find.text('Target words'), within: ReadingReaderPage);
  expect(find.widgetWithText(ListTile, 'bank'), findsNWidgets(2));
  expect(find.widgetWithText(ListTile, 'flood'), findsOneWidget);

  state.setModuleEnabled(ModuleIds.practice, false);
  await tester.pumpAndSettle();
  expect(find.byType(ReadingReaderPage), findsOneWidget);
  expect(find.text('Practice marked words'), findsNothing);
  state.setModuleEnabled(ModuleIds.practice, true);
  await tester.pumpAndSettle();
  await _tap(
    tester,
    find.text('Practice marked words'),
    within: ReadingReaderPage,
  );
  expect(find.text('Practice preview · 1 words'), findsOneWidget);
  final chosen = restored.material.targets[1];
  expect(
    find.text('${chosen.word} · ${chosen.meaning} · ${chosen.sourceName}'),
    findsOneWidget,
  );
  await _tap(tester, find.text('Open practice'), within: AlertDialog);
  final page = find.byType(PracticeSessionPage);
  await _waitFor(
    tester,
    () => page.evaluate().length == 1,
    'exact practice launch',
  );
  final practice = tester.widget<PracticeSessionPage>(page);
  final checkpoint = practice.pinnedSession;
  String? openedStatus;
  if (repository != null) {
    expect(checkpoint!.cursor, 0);
    expect(checkpoint.contentSnapshot.length, 1);
    expect(checkpoint.status, 'paused');
    await tester.pumpAndSettle();
    openedStatus = (await state.readPinnedPracticeRecovery(
      checkpoint.sessionId,
    )).status;
    expect(openedStatus, 'active');
  } else {
    expect(checkpoint, isNull);
  }
  final words = checkpoint == null
      ? practice.words
      : await repository!.readPracticeContentPositions(
          checkpoint.contentSnapshot.id,
          [0],
        );
  final entry = words.single;
  expect(entry.stableIdentityKey, chosen.identity);
  expect(entry.wordbookId, chosen.wordbookId);
  expect(entry.primaryMeaningField?.asList(), [chosen.meaning]);
  return {
    'moduleResume': {
      'paragraph': resumeProgress.paragraph,
      'evidenceTopDp': resumedTop,
    },
    if (checkpoint != null)
      'frozenReplayStatus': {
        'registered': checkpoint.status,
        'opened': openedStatus,
      },
    'replay': {
      'identity': entry.stableIdentityKey,
      'wordbookId': entry.wordbookId,
      'sourcePosition': chosen.pinned?.position,
      'count': words.length,
    },
  };
}

Map<String, Object?> _summary(SavedReading saved) => {
  'id': saved.material.id,
  'materialDigest': saved.material.digest,
  'targets': [for (final item in saved.material.targets) item.toJson()],
  'paragraph': saved.progress.paragraph,
  'marked': saved.progress.unfamiliar.toList(),
  'answers': saved.progress.answers.toList(),
};

Map<String, Object?> _ledger(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    final receipts = db.select(
      'SELECT * FROM practice_answer_receipts ORDER BY rowid',
    );
    final events = db.select('SELECT * FROM word_memory_events ORDER BY rowid');
    return {
      'receiptsCount': receipts.length,
      'memoryEventsCount': events.length,
      'sha256': sha256
          .convert(
            utf8.encode(
              jsonEncode([
                for (final rows in [receipts, events])
                  [for (final row in rows) Map.of(row)],
              ]),
            ),
          )
          .toString(),
    };
  } finally {
    db.dispose();
  }
}

Future<void> _tap(
  WidgetTester tester,
  Finder finder, {
  Type? within,
  bool settle = true,
}) async {
  await tester.pumpAndSettle();
  final root = within == null ? null : find.byType(within);
  final scrollables = root == null
      ? find.byType(Scrollable)
      : find.descendant(of: root, matching: find.byType(Scrollable));
  if (finder.evaluate().isEmpty && scrollables.evaluate().isNotEmpty) {
    final position = tester.state<ScrollableState>(scrollables.first).position;
    position.jumpTo(0);
    await tester.pump();
    while (finder.evaluate().isEmpty &&
        position.pixels < position.maxScrollExtent) {
      position.jumpTo(
        (position.pixels + 170).clamp(0.0, position.maxScrollExtent),
      );
      await tester.pump();
    }
  }
  await _waitFor(
    tester,
    () => finder.evaluate().isNotEmpty,
    finder.describeMatch(Plurality.one),
  );
  await tester.ensureVisible(finder);
  await tester.pump();
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder.hitTestable());
  if (!settle) {
    await tester.pump();
    return;
  }
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 15),
  );
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() ready,
  String label,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!ready() && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(ready(), isTrue, reason: label);
}

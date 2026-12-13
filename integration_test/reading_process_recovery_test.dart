import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/main_native.dart' as application;
import 'package:vocabulary_sleep_app/src/models/app_home_tab.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/repositories/reading_library_store.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_generation.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/ai/ai_study_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/study_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_create_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_drafts_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_library_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_content.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_reader_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_selection_page.dart';

import 'support/practice_process_sandbox.dart';
import 'support/reading_android_audio_probe.dart';
import 'support/reading_windows_audio_probe.dart';

part 'reading_draft_process_case.dart';

const _id = '8e553c1b-c6e9-484e-8ffe-f7f9d46ef2ce';
const _title = 'Station transfer';
const _source = 'Station words';
const _metadata = 'English · Practical text · Local template passage';
const _evidence = 'The notice says to transfer at platform four and wait.';
const _evidenceParagraph = 2;
const _lastParagraph = 3;
const _translation = '通知说在四号站台换乘并等候。';
const _fixtureWords = [
  ('transfer', 'change trains'),
  ('platform', 'the area beside railway tracks'),
  ('wait', 'stay until a train arrives'),
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('reading state resumes offline across application processes', (
    tester,
  ) async {
    final sandbox = PracticeProcessSandbox.open();
    final phase = Platform.isAndroid
        ? File(
            p.join(sandbox.root.path, 'reading-phase'),
          ).readAsStringSync().trim()
        : practiceProcessSetting('PRACTICE_PROCESS_TEST_PHASE');
    final workflow = practiceProcessSetting('PRACTICE_PROCESS_TEST_WORKFLOW');
    final draftVersions = workflow == 'reading-draft-versions';
    expect(phase, isIn(['save', 'reopen', if (draftVersions) 'verify']));
    final audioMeter = practiceProcessSetting('READING_NATIVE_AUDIO_METER');
    if (audioMeter != null) {
      expect(Platform.isWindows && phase == 'save' && workflow == null, isTrue);
    }
    final backgroundCut =
        Platform.isAndroid && workflow == 'reading-background';
    final androidAudio =
        Platform.isAndroid && workflow == 'reading-android-audio';
    final deleteSource = workflow == 'reading-deleted-source';
    final before = File(p.join(sandbox.root.path, 'save.json'));
    final report = File(p.join(sandbox.root.path, '$phase.json'));
    expect(report.existsSync(), isFalse);
    if (phase != 'save') expect(before.existsSync(), isTrue);
    PathProviderPlatform.instance = sandbox;
    FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
    if (!Platform.isAndroid) {
      await _disableDesktopHttp();
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      if (draftVersions) {
        tester.platformDispatcher.textScaleFactorTestValue = 1.4;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
    }
    if (phase == 'save') {
      if (draftVersions) {
        await _seedVersionWordbook(sandbox);
      } else {
        await _seedDraft(sandbox);
      }
    }

    final errorHandler = FlutterError.onError;
    application.main();
    final shell = find.byType(AppShell);
    await _until(tester, () => shell.evaluate().isNotEmpty);
    final shellContext = tester.element(shell);
    final container = ProviderScope.containerOf(shellContext);
    final state = container.read(appStateProvider);
    await _until(tester, () => state.initialized);
    FlutterError.onError = errorHandler;
    expect(container.read(aiStudyProvider)?.isEnabled ?? false, isFalse);
    final viewport = MediaQuery.sizeOf(shellContext);
    final scaledText = MediaQuery.textScalerOf(shellContext).scale(16);
    if (Platform.isAndroid) {
      expect(viewport.width, closeTo(375, 1));
      expect(viewport.height, closeTo(667, 1));
      expect(scaledText, greaterThan(16));
    }
    await _tap(tester, StudyPage, 'My reading materials');
    if (draftVersions) {
      await _verifyDraftProcess(
        tester,
        sandbox,
        state,
        phase!,
        report,
        viewport,
        scaledText,
      );
      return;
    }

    AppLifecycleState? backgroundState;
    int? resumedParagraph;
    if (phase == 'save') {
      await _saveAndRead(tester, jumpToEvidence: !backgroundCut);
      if (androidAudio || audioMeter != null) {
        final paragraphButtons = find.descendant(
          of: find.byType(ReadingReaderPage),
          matching: find.text('Read this paragraph aloud'),
        );
        expect(paragraphButtons, findsNWidgets(4));
        if (androidAudio) {
          await runReadingAndroidAudioProbe(
            tester,
            sandbox.root.path,
            state,
            speechButton: paragraphButtons.at(2),
            bookName: _source,
            queueWord: _fixtureWords.first.$1,
          );
        } else {
          await runReadingWindowsAudioProbe(
            tester,
            sandbox.root.path,
            audioMeter!,
            state,
            speechButton: paragraphButtons.at(2),
            bookName: _source,
            queueWord: _fixtureWords.first.$1,
          );
        }
      }
      if (backgroundCut) {
        backgroundState = await _scrollAndWaitForHome(tester, sandbox);
      } else {
        await _until(
          tester,
          () => _readDisk(sandbox).progress.paragraph == _evidenceParagraph,
        );
        await tester.binding.handlePopRoute();
        await _until(
          tester,
          () => find.byType(ReadingReaderPage).evaluate().isEmpty,
        );
      }
      if (deleteSource) {
        final source = state.wordbooks.singleWhere(
          (book) => book.name == _source,
        );
        await state.deleteWordbook(source);
        await _until(tester, () => !state.busy);
      }
    } else {
      final previous = jsonDecode(before.readAsStringSync()) as Map;
      expect(pid, isNot(previous['pid']));
      expect(
        _readDisk(sandbox).material.targets.map((target) => target.toJson()),
        previous['targets'],
      );
      expect(find.text('In progress · $_metadata'), findsOneWidget);
      expect(
        find.text('Target words · transfer · platform · wait'),
        findsOneWidget,
      );
      await _tap(tester, ReadingLibraryPage, 'Continue reading $_title');
      final anchor = find.byWidgetPredicate(
        (widget) =>
            widget is EditableText && widget.controller.text == _evidence,
      );
      await _until(tester, () => anchor.hitTestable().evaluate().isNotEmpty);
      expect(tester.getTopLeft(anchor).dy, inInclusiveRange(0, 160));
      expect(find.text(_translation, findRichText: true), findsOneWidget);
      resumedParagraph = _readDisk(sandbox).progress.paragraph;
      expect(resumedParagraph, _evidenceParagraph);
      // Opening the word list scrolls past the last paragraph in this fixture.
      await _tap(tester, ReadingReaderPage, 'Target words');
      for (final (word, meaning) in _fixtureWords) {
        expect(find.widgetWithText(ListTile, word), findsOneWidget);
        expect(find.textContaining(meaning), findsOneWidget);
      }
      if (deleteSource) await _checkDeletedSourcePreview(tester);
    }

    final saved = _readDisk(sandbox);
    expect(saved.material.genre, ReadingGenre.practical);
    expect(saved.material.translationLanguage, 'zh');
    expect(saved.progress.status, ReadingStatus.reading);
    expect(
      saved.progress.paragraph,
      phase == 'reopen' ? _lastParagraph : _evidenceParagraph,
    );
    expect(saved.progress.unfamiliar, {0});
    expect(saved.progress.translations, {2});
    expect(saved.progress.answers, {0});
    expect(
      saved.material.targets.map((t) => (t.word, t.meaning)),
      _fixtureWords,
    );
    expect(
      saved.material.targets.map((t) => t.sourceName),
      List.filled(3, _source),
    );
    final deletedBook = deleteSource
        ? saved.material.targets.map((t) => t.wordbookId).toSet().single
        : null;
    if (deletedBook != null) {
      expect(state.wordbooks.where((book) => book.id == deletedBook), isEmpty);
    }
    report.writeAsStringSync(
      jsonEncode({
        'phase': phase,
        'pid': pid,
        'title': saved.title,
        'language': saved.material.language,
        'genre': saved.material.genre!.name,
        'translationLanguage': saved.material.translationLanguage,
        'paragraph': saved.progress.paragraph,
        'resumedParagraph': ?resumedParagraph,
        'targets': saved.material.targets
            .map((target) => target.toJson())
            .toList(),
        'progress': jsonDecode(saved.progress.encode()),
        'receipts': 0,
        'memoryEvents': 0,
        'platform': Platform.operatingSystem,
        'viewport': {'widthDp': viewport.width, 'heightDp': viewport.height},
        'scaledText16': scaledText,
        'offlineApplicationHttp': !Platform.isAndroid,
        if (backgroundState != null) 'backgroundState': backgroundState.name,
        'deletedSourceBookId': ?deletedBook,
        if (deleteSource && phase == 'reopen') 'practiceCandidates': 0,
      }),
      flush: true,
    );
  });
}

Future<void> _disableDesktopHttp() async {
  HttpOverrides.global = OfflineProcessHttpOverrides();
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
}

Future<void> _seedReadingDatabase(
  PracticeProcessSandbox sandbox,
  Future<void> Function(AppDatabaseService) seed,
) async {
  if (File(sandbox.databasePath).existsSync()) {
    throw StateError('Refusing to seed an existing database');
  }
  final database = AppDatabaseService(WordbookImportService());
  await database.init();
  try {
    final settings = SettingsService(database)
      ..saveUiLanguage('en')
      ..saveStartupPage(AppHomeTab.study)
      ..saveFirstRunSetupCompleted(true)
      ..saveStartupTodoPromptEnabled(false)
      ..saveRemoteResourcePrewarmCompleted(true)
      ..saveWeatherEnabled(false);
    expect(settings.loadUiLanguage(), 'en');
    await seed(database);
  } finally {
    database.dispose();
  }
}

Future<void> _seedDraft(PracticeProcessSandbox sandbox) => _seedReadingDatabase(
  sandbox,
  (database) async {
    await database.importWordbook(
      sourcePath: 'custom:reading-process',
      name: _source,
      entries: [
        for (final (word, meaning) in _fixtureWords)
          WordEntryPayload(word: word, primaryGloss: meaning, fields: const []),
      ],
    );
    final book = database.getWordbooks().singleWhere(
      (book) => book.name == _source,
    );
    final targets = [
      for (final (word, _) in _fixtureWords)
        StudySenseSnapshot.fromEntry(
          database.getWords(book.id).singleWhere((entry) => entry.word == word),
          language: 'en',
          sourceName: _source,
        ).single,
    ];
    final preview = ReadingMaterial(
      id: _id,
      createdAt: DateTime.utc(2026, 12, 2),
      source: ReadingMaterialSource.template,
      title: _title,
      language: 'en',
      genre: ReadingGenre.practical,
      translationLanguage: 'zh',
      targets: targets,
      paragraphs: [
        for (final opening in ['First notice.', 'Morning notice.'])
          ReadingParagraph([
            ReadingSpan(
              '$opening ${List.filled(26, 'Read the next update.').join(' ')}',
            ),
          ]),
        ReadingParagraph(const [
          ReadingSpan('The notice says to '),
          ReadingSpan('transfer', target: 0),
          ReadingSpan(' at '),
          ReadingSpan('platform', target: 1),
          ReadingSpan(' four and '),
          ReadingSpan('wait', target: 2),
          ReadingSpan('.'),
        ], translation: _translation),
        ReadingParagraph([
          ReadingSpan(List.filled(34, 'Check the departures board.').join(' ')),
        ]),
      ],
      questions: const [
        ReadingQuestion('Where should you transfer?', 'At platform four.', 2),
      ],
    );
    database.readingLibrary.saveDraft(
      ReadingDraft(targets: targets, preview: preview).encode(),
    );
    expect(database.readingLibrary.list(), isEmpty);
  },
);

Future<void> _saveAndRead(
  WidgetTester tester, {
  required bool jumpToEvidence,
}) async {
  await _tap(tester, ReadingLibraryPage, 'Continue editing the draft');
  await _tap(tester, ReadingCreatePage, 'Open the reader');
  expect(find.text(_metadata), findsOneWidget);
  expect(find.text('Translation language · Chinese'), findsOneWidget);
  await _tap(tester, ReadingReaderPage, 'Save to my library');
  await _tap(tester, ReadingReaderPage, 'Show paragraph translation');
  await _tap(tester, ReadingReaderPage, 'Target words');
  await _tap(tester, ReadingReaderPage, 'transfer');
  await _tap(tester, BottomSheet, 'Mark as unfamiliar');
  await _tap(tester, ReadingReaderPage, 'Reading self-check');
  expect(find.text('At platform four.', findRichText: true), findsNothing);
  await _tap(tester, ReadingReaderPage, 'Reveal answer');
  if (jumpToEvidence) {
    await _tap(tester, ReadingReaderPage, 'Go to the passage evidence');
  }
}

Future<void> _checkDeletedSourcePreview(WidgetTester tester) async {
  await _tap(tester, ReadingReaderPage, 'Practice marked words');
  expect(find.text('Practice preview · 0 words'), findsOneWidget);
  expect(find.text('transfer · change trains · Station words'), findsOneWidget);
  final open = find.widgetWithText(FilledButton, 'Open practice');
  expect(tester.widget<FilledButton>(open).onPressed, isNull);
  await _tap(tester, AlertDialog, 'Cancel');
  await _tap(tester, ReadingReaderPage, 'Reading self-check');
  expect(find.text('At platform four.', findRichText: true), findsOneWidget);
}

Future<AppLifecycleState> _scrollAndWaitForHome(
  WidgetTester tester,
  PracticeProcessSandbox sandbox,
) async {
  final scrollable = find
      .descendant(
        of: find.byType(ReadingReaderPage),
        matching: find.byType(Scrollable),
      )
      .first;
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(0);
  await tester.pumpAndSettle();
  const targetParagraph = 2;
  final content = tester.widget<ReadingReaderContent>(
    find.byType(ReadingReaderContent),
  );
  final render = content.anchors[targetParagraph].currentContext!
      .findRenderObject()!;
  final targetOffset = RenderAbstractViewport.of(
    render,
  ).getOffsetToReveal(render, 0).offset;
  expect(targetOffset, inInclusiveRange(100, position.maxScrollExtent));
  final bounds = tester.getRect(scrollable);
  final drag = await tester.startGesture(
    Offset(bounds.left + 10, bounds.center.dy),
  );
  await drag.moveBy(const Offset(0, -90));
  await drag.moveBy(Offset(0, position.pixels - targetOffset));
  await tester.pump();
  expect(position.pixels, closeTo(targetOffset, 1));
  final previous = _readDisk(sandbox).progress.paragraph;
  expect(previous, 0);

  // The host presses Android Home while the synthetic pointer is still down.
  final backgrounded = Completer<AppLifecycleState>();
  final lifecycle = AppLifecycleListener(
    onStateChange: (state) {
      if (!backgrounded.isCompleted &&
          (state == AppLifecycleState.hidden ||
              state == AppLifecycleState.paused)) {
        backgrounded.complete(state);
      }
    },
  );
  try {
    File(p.join(sandbox.root.path, 'background-ready.json')).writeAsStringSync(
      jsonEncode({
        'pid': pid,
        'previousParagraph': previous,
        'targetParagraph': targetParagraph,
        'scrollOffset': position.pixels,
      }),
      flush: true,
    );
    return await backgrounded.future.timeout(const Duration(seconds: 50));
  } finally {
    lifecycle.dispose();
  }
}

SavedReading _readDisk(PracticeProcessSandbox sandbox) {
  final db = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
  try {
    for (final table in ['practice_answer_receipts', 'word_memory_events']) {
      if (db.select('SELECT 1 FROM sqlite_schema WHERE name=?', [
        table,
      ]).isNotEmpty) {
        expect(
          db.select('SELECT count(*) FROM $table').single.values.single,
          0,
        );
      }
    }
    return ReadingLibraryStore(db).load(_id)!;
  } finally {
    db.dispose();
  }
}

Future<void> _tap(WidgetTester tester, Type routeType, String text) =>
    _tapReadingControl(tester, routeType, find.text(text), reason: text);

Future<void> _tapReadingControl(
  WidgetTester tester,
  Type routeType,
  Finder target, {
  String? reason,
}) async {
  final route = find.byType(routeType);
  final finder = find.descendant(of: route, matching: target);
  await _until(tester, () => route.evaluate().isNotEmpty);
  if (finder.evaluate().isEmpty) {
    final scrollables = find.descendant(
      of: route,
      matching: find.byType(Scrollable),
    );
    if (scrollables.evaluate().isNotEmpty) {
      final position = tester
          .state<ScrollableState>(scrollables.first)
          .position;
      while (finder.evaluate().isEmpty &&
          position.pixels < position.maxScrollExtent) {
        position.jumpTo(
          (position.pixels + 190)
              .clamp(0.0, position.maxScrollExtent)
              .toDouble(),
        );
        await tester.pump();
      }
    }
  }
  await _until(tester, () => finder.evaluate().isNotEmpty);
  await tester.ensureVisible(finder);
  await tester.pump();
  expect(finder.hitTestable(), findsOneWidget, reason: reason);
  await tester.tap(finder.hitTestable());
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 8),
  );
}

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var attempts = 0; attempts < 240; attempts++) {
    if (ready()) return;
    await tester.pump(const Duration(milliseconds: 50));
  }
  fail('Timed out waiting for the application or saved reading');
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' as riverpod;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart' show ChangeNotifierProvider;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovered_session.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/practice_collection_entries.dart';
import 'package:vocabulary_sleep_app/src/repositories/wordbook_repository.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_today_plan.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/theme/app_theme.dart';
import 'app_state_test_doubles.dart';

class RecoveryUiState extends AppState {
  RecoveryUiState({
    required super.database,
    required super.settings,
    required super.playback,
    required super.ambient,
    required super.asr,
    required super.focusService,
    super.wordbookRepository,
  });
  int pronunciationRequests = 0;
  int pendingTodayReads = 0;
  int pendingCollectionReads = 0;
  @override
  Future<PracticeCollectionEntries?> practiceCollectionsAsync() async {
    pendingCollectionReads++;
    try {
      return await super.practiceCollectionsAsync();
    } finally {
      pendingCollectionReads--;
    }
  }

  @override
  Future<LearningTodayPlan?> learningTodayPlanAsync({DateTime? now}) async {
    pendingTodayReads++;
    try {
      return await super.learningTodayPlanAsync(now: now);
    } finally {
      pendingTodayReads--;
    }
  }

  @override
  Future<void> previewPronunciation(String word) async {
    pronunciationRequests++;
    await super.previewPronunciation(word);
  }

  Completer<void>? prepareGate;
  Object? prepareError;
  final List<String> preparationIds = [];
  @override
  Future<void> preparePracticeRecovery(
    PracticeRecoveryContext context,
    Map<String, Object?> view,
  ) async {
    preparationIds.add(context.sessionId);
    await prepareGate?.future;
    if (prepareError case final error?) {
      prepareError = null;
      throw error;
    }
    await super.preparePracticeRecovery(context, view);
  }

  Completer<void>? readGate;
  bool failList = false;
  bool unsupported = false;
  final List<int> offsets = [];
  @override
  Future<PracticeRecoveredSession> readPracticeRecovery(String id) async {
    await readGate?.future;
    return super.readPracticeRecovery(id);
  }

  @override
  Future<List<Map<String, Object?>>> listPracticeRecovery({
    int limit = 50,
    int offset = 0,
  }) {
    offsets.add(offset);
    if (unsupported) {
      return Future.error(UnsupportedError('storage unavailable'));
    }
    if (failList) {
      failList = false;
      return Future.error(StateError('injected list failure'));
    }
    return super.listPracticeRecovery(limit: limit, offset: offset);
  }
}

class PracticeRecoveryHarness {
  PracticeRecoveryHarness({
    this.createWordbookRepository,
    this.playbackOverride,
  });

  final WordbookRepository Function(AppDatabaseService)?
  createWordbookRepository;
  final TrackingPlaybackService? playbackOverride;
  static const channel = MethodChannel('plugins.flutter.io/path_provider');
  static const preferences = PracticeSessionPreferences(
    showAnswerFeedbackDialog: false,
  );
  late Directory temp;
  late AppDatabaseService database;
  late RecoveryUiState state;
  late Database sql;
  late List<WordEntry> words;
  bool previewFont = false;
  Future<void> loadPreviewFont() async {
    final windows = Platform.environment['WINDIR'];
    if (windows == null) return;
    final file = File('$windows/Fonts/segoeui.ttf');
    if (!await file.exists()) return;
    final loader = FontLoader('RecoveryPreview')
      ..addFont(file.readAsBytes().then(ByteData.sublistView));
    await loader.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
    previewFont = true;
  }

  RecoveryUiState createState() {
    final settings = SettingsService(database);
    return RecoveryUiState(
      database: database,
      wordbookRepository: createWordbookRepository?.call(database),
      settings: settings,
      playback: playbackOverride ?? TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
    );
  }

  Future<void> setUp() async {
    temp = await Directory.systemTemp.createTemp('practice-recovery-ui-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => temp.path);
    AppLogService.instance.resetForTest();
    database = AppDatabaseService(WordbookImportService());
    await database.init();
    await database.importWordbook(
      sourcePath: 'custom:recovery-ui',
      name: 'Original book',
      entries: const [
        WordEntryPayload(word: 'alpha', primaryGloss: 'first', fields: []),
        WordEntryPayload(word: 'beta', primaryGloss: 'second', fields: []),
      ],
    );
    final book = database.getWordbooks().firstWhere(
      (b) => b.path == 'custom:recovery-ui',
    );
    words = database.getWords(book.id);
    state = createState();
    state.setUiLanguage('en');
    sql = sqlite3.open(database.dbPath);
  }

  Future<void> tearDown() async {
    if (state.prepareGate case final gate?) {
      if (!gate.isCompleted) gate.complete();
    }
    if (state.readGate case final gate?) {
      if (!gate.isCompleted) gate.complete();
    }
    await state.closePracticePersistence();
    if (!state.isDisposed) state.dispose();
    sql.dispose();
    database.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await temp.delete(recursive: true);
  }

  Future<void> seed({
    String id = 'saved',
    List<WordEntry>? queue,
    int answered = 1,
    bool shuffled = true,
    List<AnswerQuality>? qualities,
  }) async {
    final entries = queue ?? words;
    final definition = PracticeRecoveryContext(
      sessionId: id,
      title: 'Original session',
      words: entries,
      shuffled: shuffled,
      rotationKey: 'original-scope',
      rotationSource: PracticeRoundSource.currentScope.name,
      rotationSourceCount: entries.length,
      rotationBatchSize: entries.length,
      rotationCursorAdvance: entries.length,
    );
    await state.preparePracticeRecovery(definition, preferences.toJsonMap());
    for (var i = 0; i < answered; i++) {
      final input = PracticeSessionSubmission(
        question: PracticeQuestionIdentity(sessionId: id, index: i),
        entry: entries[i],
        remembered: qualities?[i].isRemembered ?? i.isOdd,
        quality: qualities?[i],
        createdAt: DateTime.now(),
        weakReasonIds: i.isOdd ? [] : ['spelling'],
        addToWrongNotebook: false,
        addToTask: !i.isOdd,
        recoveryView: preferences.toJsonMap(),
        questionType: 'flashcard',
      );
      await state.commitPracticeSessionAnswer(
        submission: input,
        title: 'Original session',
        words: entries,
        recoveryContext: definition,
      );
    }
    if (answered < entries.length) {
      await state.setPracticeRecoveryStatus(id, 'paused');
    }
  }

  Future<void> rebuildState() async {
    await state.closePracticePersistence();
    if (!state.isDisposed) state.dispose();
    database = AppDatabaseService(WordbookImportService());
    await database.init();
    state = createState();
    state.setUiLanguage('en');
  }

  ThemeData get previewTheme {
    final theme = buildAppTheme(state.config.appearance);
    if (!previewFont) return theme;
    return theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamily: 'RecoveryPreview'),
      chipTheme: theme.chipTheme.copyWith(
        labelStyle: theme.chipTheme.labelStyle?.copyWith(
          fontFamily: 'RecoveryPreview',
        ),
        secondaryLabelStyle: theme.chipTheme.secondaryLabelStyle?.copyWith(
          fontFamily: 'RecoveryPreview',
        ),
      ),
      primaryTextTheme: theme.primaryTextTheme.apply(
        fontFamily: 'RecoveryPreview',
      ),
      appBarTheme: theme.appBarTheme.copyWith(
        titleTextStyle:
            (theme.appBarTheme.titleTextStyle ?? const TextStyle(fontSize: 20))
                .copyWith(fontFamily: 'RecoveryPreview'),
      ),
    );
  }

  Future<void> mount(
    WidgetTester tester,
    Widget page, {
    double textScale = 1,
    bool settle = true,
  }) async {
    await drive(
      tester,
      () async => tester.pumpWidget(
        riverpod.ProviderScope(
          overrides: [appStateProvider.overrideWith((_) => state)],
          child: ChangeNotifierProvider<AppState>.value(
            value: state,
            child: MaterialApp(
              theme: previewTheme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(textScale)),
                child: RepaintBoundary(
                  key: const ValueKey('practice-recovery-capture'),
                  child: child!,
                ),
              ),
              home: page,
            ),
          ),
        ),
      ),
      settle: settle,
    );
  }

  Future<void> drive(
    WidgetTester tester,
    FutureOr<void> Function() action, {
    bool settle = true,
  }) async {
    await tester.runAsync(() async {
      await action();
      await Future<void>.delayed(Duration.zero);
      await state.waitForPracticeSubmission();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await Future<void>.delayed(Duration.zero);
      await state.waitForPracticeSubmission();
      await tester.pump();
      // Route visibility/revision listeners can start a follow-up native read
      // at the end of that frame. Drain it before entering fake-async settling.
      await Future<void>.delayed(Duration.zero);
      await state.waitForPracticeSubmission();
      await tester.pump();
      final collectionDeadline = DateTime.now().add(
        const Duration(seconds: 10),
      );
      await Future<void>.delayed(Duration.zero);
      while (state.pendingCollectionReads > 0 ||
          find
              .byKey(const ValueKey('practice-collections-loading'))
              .evaluate()
              .isNotEmpty ||
          find
              .byKey(const ValueKey('practice-collections-launching'))
              .evaluate()
              .isNotEmpty) {
        if (DateTime.now().isAfter(collectionDeadline)) {
          throw StateError('Collection UI did not settle');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump(const Duration(milliseconds: 100));
      }
    });
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder, {bool settle = true}) =>
      drive(tester, () async {
        await tester.ensureVisible(finder);
        await tester.pump();
        await tester.tap(finder);
      }, settle: settle);
  Future<void> disposeUi(WidgetTester tester) async {
    await drive(tester, () async => tester.pumpWidget(const SizedBox.shrink()));
    // Widget disposal invalidates a read but cannot cancel its native DB handle.
    // Advance both event loops so its completion runs before deleting the DB.
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (state.pendingTodayReads > 0 || state.pendingCollectionReads > 0) {
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('Practice reads did not finish during UI disposal');
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
  }
}

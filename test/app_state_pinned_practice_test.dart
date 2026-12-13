import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_user_store_v2.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/learning/pinned_practice_session_controller.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'support/lexicon_package_fixture.dart';
import 'test_support/app_state_test_doubles.dart';

class _Repository extends LexiconWordbookRepositoryV2 {
  _Repository(super.catalog)
    : super(
        presentation: () =>
            const LexiconPresentationV2(revision: 'test', fieldLabel: _label),
      );
  static String _label(String key) => key;
  final reads = <(int, int)>[];
  bool failRead = false;
  @override
  Future<List<WordEntry>> readPracticeContent(
    String id, {
    required int offset,
    required int limit,
  }) async {
    reads.add((offset, limit));
    if (failRead) throw StateError('injected content read failure');
    return super.readPracticeContent(id, offset: offset, limit: limit);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final view = PracticeSessionPreferences.defaults.toJsonMap();
  late Directory root;
  late AppDatabaseService app;
  late LexiconApplicationCatalogV2 catalog;
  late LexiconPackageFixture fixture;
  late _Repository repository;
  late AppState state;
  late WordEntry summary;
  PinnedPracticeSessionController? controller;
  AppState createState() {
    final settings = SettingsService(app);
    return AppState(
      database: app,
      settings: settings,
      wordbookRepository: repository,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(app, settings: settings),
    );
  }

  Future<PracticeRecoveryContext> context(int count) async {
    final pin = await state.capturePinnedPracticeContent(
      wordbookId: summary.wordbookId,
      orderedIds: List.filled(count, summary.id!),
    );
    return PracticeRecoveryContext.pinned(
      sessionId: 'pinned-$count',
      title: 'Pinned session',
      contentSnapshot: pin,
      shuffled: false,
    );
  }

  PracticeSessionSubmission answer({
    bool remembered = true,
    bool addToTask = false,
  }) => PracticeSessionSubmission(
    question: controller!.question!,
    entry: controller!.currentWord!,
    remembered: remembered,
    addToTask: addToTask,
    createdAt: DateTime(2026, 11, 12),
    recoveryView: view,
    questionType: 'flashcard',
    contentSnapshotId: controller!.checkpoint.contentSnapshot.id,
  );
  void edit(String lemma, int version) =>
      LexiconUserStoreV2(app.isolatedConnection).saveOverlay(
        studyId: summary.entryUid!,
        base: LexiconEntryV2.fromJson(fixture.entries.single),
        operations: [
          LexiconOverlayOp.set(['lemma'], lemma),
        ],
        expectedVersion: version,
        eventId: 'edit-$version',
      );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('app-pinned-session-');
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
    final book = await catalog.installNewBook(
      fixture.root.path,
      name: 'Fixture',
      glossLanguage: 'zh',
    );
    summary = app.getWordsLite(book).single;
    repository = _Repository(catalog);
    state = createState();
  });
  tearDown(() async {
    await controller?.close();
    controller = null;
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

  test(
    '50k actual AppState session reads a bounded window and commits without a word queue',
    () async {
      final recovery = await context(50000);
      controller = await state.startPinnedPracticeSession(
        context: recovery,
        view: view,
        pageSize: 4,
      );
      expect(repository.reads, isEmpty);
      await controller!.prepare();
      expect(repository.reads, [(0, 4)]);
      await expectLater(
        state.commitPracticeSessionAnswer(
          submission: answer(),
          title: 'changed',
          words: const [],
          recoveryContext: recovery,
        ),
        throwsStateError,
      );
      for (var i = 0; i < 5; i++) {
        await controller!.submit(answer(remembered: false, addToTask: true));
      }
      expect(repository.reads, [(0, 4), (4, 4)]);
      expect(controller!.cachedEntryCount, 4);
      expect(controller!.checkpoint.cursor, 5);
      expect(
        app.isolatedConnection.select('SELECT * FROM word_memory_events'),
        hasLength(5),
      );
      expect(
        app.getWords(app.getSpecialWordbook('task')!.id).single.id,
        summary.id,
      );
      expect(
        app.isolatedConnection.select('SELECT * FROM words'),
        hasLength(1),
      );
      final receipts = await state.readPinnedPracticeAnswers(
        controller!.checkpoint,
      );
      expect(receipts, hasLength(5));
      expect(receipts.every((answer) => answer.wordId == summary.id), true);
    },
  );

  test(
    'pause restart and completion retain historical content after later editing',
    () async {
      edit('historical', 0);
      final recovery = await context(3);
      controller = await state.startPinnedPracticeSession(
        context: recovery,
        view: view,
        pageSize: 1,
      );
      await controller!.prepare();
      expect(controller!.currentWord!.word, 'historical');
      await controller!.submit(answer());
      await controller!.pause();
      await controller!.close();
      controller = null;
      await state.closePracticePersistence();
      final path = app.dbPath;
      await catalog.close();
      state.dispose();
      app = await AppDatabaseService.openIsolated(path);
      catalog = await LexiconApplicationCatalogV2.open(
        app,
        p.join(root.path, 'content'),
      );
      repository = _Repository(catalog);
      edit('new editing', 1);
      state = createState();
      controller = await state.openPinnedPracticeSession(
        recovery.sessionId,
        pageSize: 1,
      );
      await controller!.prepare();
      expect(controller!.phase, PinnedPracticePhase.paused);
      await controller!.resume();
      expect(controller!.checkpoint.cursor, 1);
      expect(controller!.currentWord!.word, 'historical');
      await controller!.submit(answer());
      await controller!.submit(answer());
      expect(controller!.phase, PinnedPracticePhase.completed);
      expect(controller!.cachedEntryCount, 0);
      expect(
        (await state.readPinnedPracticeRecovery(recovery.sessionId)).remembered,
        3,
      );
    },
  );

  test(
    'AppState prepares pinned objective content and commits its identity',
    () async {
      edit('historical', 0);
      controller = await state.startPinnedPracticeSession(
        context: await context(2),
        view: view,
      );
      await controller!.prepare();
      edit('later', 1);
      final question = await state.preparePinnedPracticeQuestion(
        controller!.checkpoint,
        PracticeQuestionType.spelling,
      );
      expect(question.word.word, 'historical');
      expect(question.snapshotId, controller!.checkpoint.contentSnapshot.id);
      expect(question.position, controller!.question!.index);
      expect(question.resolved, PracticeQuestionType.spelling);
      await controller!.submit(
        PracticeSessionSubmission(
          question: controller!.question!,
          entry: question.word,
          remembered: true,
          createdAt: DateTime(2026, 11, 12),
          recoveryView: view,
          questionType: question.resolved.storageValue,
          objectiveCorrect: true,
          contentSnapshotId: question.snapshotId,
        ),
      );
      final outcome = await state.readPinnedPracticeOutcome(
        controller!.checkpoint,
      );
      expect(outcome.objectiveAnswered, 1);
      expect(outcome.objectiveCorrect, 1);
      final fallback = await state.preparePinnedPracticeQuestion(
        controller!.checkpoint,
        PracticeQuestionType.meaningChoice,
      );
      expect(fallback.position, 1);
      expect(fallback.resolved, PracticeQuestionType.flashcard);
      expect(fallback.options, isEmpty);
    },
  );

  test(
    'committed answer survives next-page failure and stale preferences are rejected',
    () async {
      final recovery = await context(3);
      controller = await state.startPinnedPracticeSession(
        context: recovery,
        view: view,
        pageSize: 1,
      );
      await controller!.prepare();
      repository.failRead = true;
      await expectLater(controller!.submit(answer()), throwsStateError);
      expect(controller!.checkpoint.cursor, 1);
      expect(controller!.pendingSubmission, isNull);
      repository.failRead = false;
      await controller!.prepare();
      final stale = await state.openPinnedPracticeSession(
        recovery.sessionId,
        pageSize: 1,
      );
      try {
        await stale.prepare();
        await controller!.submit(answer());
        await expectLater(stale.saveView(view), throwsA(anything));
        expect(stale.checkpoint.cursor, 1);
        await stale.refresh();
        expect(stale.checkpoint.cursor, 2);
      } finally {
        await stale.close();
      }
      expect(
        app.isolatedConnection.select('SELECT * FROM word_memory_events'),
        hasLength(2),
      );
    },
  );
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_edit_draft_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_book_update_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_book_update_preview_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_practice_content_snapshot_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_pinned_recovery_checkpoint.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_user_store_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_local_directory_v2.dart';
import 'package:vocabulary_sleep_app/src/services/learning/pinned_practice_question.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/practice_result_words_page.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_practice_action.dart';
import 'package:vocabulary_sleep_app/src/ui/reading/reading_selection_page.dart';

import 'package:vocabulary_sleep_app/src/services/lexicon_runtime_selection_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_restore_preview_v2.dart';
import '../support/lexicon_package_fixture.dart';
import 'practice_recovery_harness.dart';
import 'app_state_test_doubles.dart';

class PinnedUiRepository extends LexiconWordbookRepositoryV2 {
  PinnedUiRepository(
    super.catalog, {
    super.runtimeSelection,
    super.offlineDirectory,
  }) : super(
         presentation: () =>
             const LexiconPresentationV2(revision: 'ui', fieldLabel: _label),
       );
  static String _label(String key) => key;
  bool loseRestoreReply = false;
  bool failRestore = false;
  final restoreRequests = <String>[];
  @override
  Future<void> confirmPortableRestore(
    LexiconRestorePreviewV2 preview,
    String requestId,
  ) async {
    restoreRequests.add(requestId);
    if (failRestore) throw StateError('Injected restore failure');
    await super.confirmPortableRestore(preview, requestId);
    if (loseRestoreReply) {
      loseRestoreReply = false;
      throw StateError('Lost restore reply');
    }
  }

  Completer<void>? updateGate;
  bool loseUpdateReply = false;
  final updateRequests = <String>[];
  Completer<void>? updatePreviewGate;
  final updatePreviews = <LexiconBookUpdatePreviewV2>[];

  @override
  Future<LexiconBookUpdatePreviewV2> previewCanonicalBookUpdate(
    String source, {
    required int wordbookId,
  }) async {
    final result = await super.previewCanonicalBookUpdate(
      source,
      wordbookId: wordbookId,
    );
    updatePreviews.add(result);
    await updatePreviewGate?.future;
    return result;
  }

  Completer<void>? loadGate;
  final loadRequests = <int>[];

  @override
  Future<LexiconBookUpdateV2> updateCanonicalBook(
    String source, {
    required int wordbookId,
    required int expectedGeneration,
    required String requestId,
    String? expectedPackageId,
  }) async {
    updateRequests.add(requestId);
    await updateGate?.future;
    final result = await super.updateCanonicalBook(
      source,
      wordbookId: wordbookId,
      expectedGeneration: expectedGeneration,
      requestId: requestId,
      expectedPackageId: expectedPackageId,
    );
    if (loseUpdateReply) {
      loseUpdateReply = false;
      throw StateError('Lost update reply');
    }
    return result;
  }

  @override
  Future<List<WordEntry>> getWordsLiteAsync(
    int wordbookId, {
    int limit = 100,
    int offset = 0,
  }) async {
    loadRequests.add(wordbookId);
    final result = await super.getWordsLiteAsync(
      wordbookId,
      limit: limit,
      offset: offset,
    );
    await loadGate?.future;
    return result;
  }

  bool failQuestion = false;
  bool loseEditReply = false;
  Completer<void>? editGate;
  final editRequests = <String>[];
  bool failEditLoad = false;
  List<LexiconOverlayConflict> editConflicts = [];
  @override
  Future<LexiconEditDraftV2> loadEditDraft(WordEntry summary) async {
    if (failEditLoad) throw StateError('injected edit load failure');
    final draft = await super.loadEditDraft(summary);
    if (editConflicts.isEmpty) return draft;
    return LexiconEditDraftV2(
      summary: draft.summary,
      upstream: draft.upstream,
      current: draft.current,
      overlayVersion: draft.overlayVersion,
      operations: draft.operations,
      conflicts: editConflicts,
    );
  }

  @override
  Future<int> saveEditDraft(
    LexiconEditDraftV2 draft,
    List<LexiconOverlayOp> operations, {
    required String eventId,
  }) async {
    editRequests.add(eventId);
    await editGate?.future;
    final version = await super.saveEditDraft(
      draft,
      operations,
      eventId: eventId,
    );
    if (loseEditReply) {
      loseEditReply = false;
      throw StateError('injected lost edit reply');
    }
    return version;
  }

  bool failPreview = false;
  int previewReads = 0;
  int? previewLengthLimit;
  final previewLengths = <int>[];
  Completer<void>? questionGate;
  Completer<void>? captureGate;
  bool loseCaptureReply = false;
  final captureRequests = <(String?, List<int>)>[];
  @override
  Future<LexiconPracticeContentSnapshotV2> capturePracticeContent({
    required int wordbookId,
    required List<int> orderedIds,
    String? requestId,
    PracticeContentScopeV2 scope = PracticeContentScopeV2.wordbook,
  }) async {
    captureRequests.add((requestId, List.of(orderedIds)));
    await captureGate?.future;
    final result = await super.capturePracticeContent(
      wordbookId: wordbookId,
      orderedIds: orderedIds,
      requestId: requestId,
      scope: scope,
    );
    if (loseCaptureReply) {
      loseCaptureReply = false;
      throw StateError('injected lost capture acknowledgement');
    }
    return result;
  }

  final requested = <PracticeQuestionType>[];
  @override
  Future<List<WordEntry>> readPracticeContentPositions(
    String id,
    List<int> positions,
  ) {
    previewReads++;
    previewLengths.add(positions.length);
    if (failPreview) {
      return Future.error(StateError('injected preview read failure'));
    }
    if (previewLengthLimit case final max? when positions.length > max) {
      return Future.error(const PracticeContentPageLimitException());
    }
    return super.readPracticeContentPositions(id, positions);
  }

  @override
  Future<PinnedPracticeQuestion> preparePracticeQuestion(
    String id,
    int position,
    PracticeQuestionType type,
  ) async {
    requested.add(type);
    await questionGate?.future;
    if (failQuestion) throw StateError('injected question read failure');
    return super.preparePracticeQuestion(id, position, type);
  }
}

class PinnedPracticeUiHarness extends PracticeRecoveryHarness {
  PinnedPracticeUiHarness({
    this.itemCount = 3,
    this.enableRuntimeSelection = false,
    this.compactReferences = false,
    this.buildOfflineDirectory,
    TrackingPlaybackService? playback,
  }) : playback = playback ?? TrackingPlaybackService();
  final bool enableRuntimeSelection;
  final bool compactReferences;
  final int itemCount;
  final TrackingPlaybackService playback;
  final Future<LexiconLocalDirectoryV2> Function(LexiconPackageFixture)?
  buildOfflineDirectory;
  late LexiconApplicationCatalogV2 catalog;
  late LexiconPackageFixture fixture;
  late PinnedUiRepository repository;
  @override
  Future<void> setUp() async {
    temp = await Directory.systemTemp.createTemp('pinned-practice-ui-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          PracticeRecoveryHarness.channel,
          (_) async => temp.path,
        );
    AppLogService.instance.resetForTest();
    database = await AppDatabaseService.createIsolated(
      p.join(temp.path, 'app.sqlite'),
    );
    catalog = await LexiconApplicationCatalogV2.open(
      database,
      p.join(temp.path, 'content'),
      compactReferences: compactReferences,
    );
    fixture = await LexiconPackageFixture.create(p.join(temp.path, 'source'));
    final content = sqlite3.open(p.join(fixture.root.path, 'content.sqlite'));
    for (var i = 2; i <= itemCount; i++) {
      final item = {
        ...fixture.items.first,
        'item_id': '33333333-3333-4333-8333-${i.toString().padLeft(12, '0')}',
        'ordinal': i,
      };
      fixture.items.add(item);
      content.execute('INSERT INTO book_items VALUES (?,?,?,?,?)', [
        item['item_id'],
        item['book_id'],
        item['entry_id'],
        i,
        jsonEncode(item['source_ref']),
      ]);
    }
    content.dispose();
    fixture.manifest['items'] = itemCount;
    await fixture.writeShard('items', fixture.items);
    await fixture.resignDatabase();
    final book = await catalog.installNewBook(
      fixture.root.path,
      name: 'Pinned book',
      glossLanguage: 'zh',
    );
    words = database.getWordsLite(book);
    for (var i = 0; i < 3; i++) {
      edit(
        i,
        ['alpha', 'beta', 'gamma'][i],
        ['first', 'second', 'third'][i],
        0,
      );
    }
    final selection = enableRuntimeSelection
        ? await LexiconRuntimeSelectionV2.open(
            temp.path,
            initialDatabasePath: database.dbPath,
            initialContentRoot: catalog.installer.root,
          )
        : null;
    final offlineDirectory = await buildOfflineDirectory?.call(fixture);
    repository = PinnedUiRepository(
      catalog,
      runtimeSelection: selection,
      offlineDirectory: offlineDirectory,
    );
    final settings = SettingsService(database);
    state = RecoveryUiState(
      database: database,
      settings: settings,
      wordbookRepository: repository,
      playback: playback,
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
    );
    state.setUiLanguage('en');
    state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: false);
    sql = sqlite3.open(database.dbPath);
  }

  void edit(
    int index,
    String lemma,
    String meaning,
    int version, {
    String glossLanguage = 'zh',
  }) => LexiconUserStoreV2(database.isolatedConnection).saveOverlay(
    studyId: words[index].entryUid!,
    base: LexiconEntryV2.fromJson(fixture.entries.single),
    operations: [
      LexiconOverlayOp.set(['lemma'], lemma),
      LexiconOverlayOp.set(
        ['senses'],
        [
          {
            'glosses': [
              {'language': glossLanguage, 'text': meaning},
            ],
          },
        ],
      ),
    ],
    expectedVersion: version,
    eventId: 'ui-edit-$index-$version',
  );

  Future<PracticePinnedRecoveryCheckpoint> pin({
    String id = 'pinned',
    List<int>? ids,
    PracticeQuestionType mode = PracticeQuestionType.flashcard,
  }) async {
    final snapshot = await state.capturePinnedPracticeContent(
      wordbookId: words.first.wordbookId,
      orderedIds: ids ?? words.map((w) => w.id!).toList(),
    );
    await state.preparePracticeRecovery(
      PracticeRecoveryContext.pinned(
        sessionId: id,
        title: 'Pinned session',
        contentSnapshot: snapshot,
        shuffled: false,
      ),
      PracticeSessionPreferences(
        defaultQuestionType: mode,
        showAnswerFeedbackDialog: false,
      ).toJsonMap(),
    );
    return state.readPinnedPracticeRecovery(id);
  }

  Future<void> settlePinned(WidgetTester tester) async {
    final waiting = [
      find.byKey(const ValueKey('practice-preparation-loading')),
      for (final route in [ReadingPracticeAction, ReadingSelectionPage])
        find.descendant(
          of: find.byType(route),
          matching: find.byType(LinearProgressIndicator),
        ),
      find.descendant(
        of: find.byType(PracticeResultWordsPage),
        matching: find.byType(CircularProgressIndicator),
      ),
    ];
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      do {
        await Future<void>.delayed(const Duration(milliseconds: 15));
        await tester.pump(const Duration(milliseconds: 100));
        await state.waitForPracticeSubmission();
        if (DateTime.now().isAfter(deadline)) {
          throw StateError('Pinned UI failed to settle');
        }
      } while (waiting.any((finder) => finder.evaluate().isNotEmpty));
      // Route replacement can dispose the previous controller at the end of an
      // animation. Keep its async pause in the real event loop, too.
      await tester.pumpAndSettle();
      await Future<void>.delayed(Duration.zero);
      await state.waitForPracticeSubmission();
      await tester.pump();
    });
    expect(tester.takeException(), isNull);
  }

  @override
  Future<void> tearDown() async {
    for (final gate in [
      repository.updateGate,
      repository.loadGate,
      repository.updatePreviewGate,
    ]) {
      if (gate != null && !gate.isCompleted) gate.complete();
    }
    if (repository.editGate case final gate?) {
      if (!gate.isCompleted) gate.complete();
    }
    if (repository.captureGate case final gate?) {
      if (!gate.isCompleted) gate.complete();
    }
    if (repository.questionGate case final gate?) {
      if (!gate.isCompleted) gate.complete();
    }
    await catalog.close();
    await super.tearDown();
  }
}

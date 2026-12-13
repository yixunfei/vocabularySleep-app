import 'dart:io';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_practice_content_snapshot_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_rollback_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/wordbook_repository.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_rollback_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import '../support/lexicon_package_fixture.dart';
import '../support/lexicon_update_fixture.dart';
import '../support/lexicon_shadow_process_fixture.dart';
import 'app_state_test_doubles.dart';
import 'practice_recovery_harness.dart';

class RollbackPracticeHarness extends PracticeRecoveryHarness {
  late LexiconRollbackWordbookRepositoryV2 repository;
  late LexiconPracticeContentSnapshotV2 snapshot;
  late String directory, current, legacy, firstReceipt;
  late int book;
  final view = const PracticeSessionPreferences(
    showAnswerFeedbackDialog: false,
  ).toJsonMap();
  String revision = 'test';

  RecoveryUiState _state(WordbookRepository repository) {
    final settings = SettingsService(database);
    return RecoveryUiState(
      database: database,
      settings: settings,
      wordbookRepository: repository,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
    );
  }

  static String label(String key) => key;
  void seal(String path) {
    final db = sqlite3.open(path);
    try {
      db.execute('PRAGMA journal_mode=DELETE');
    } finally {
      db.dispose();
    }
  }

  @override
  Future<void> setUp() async {
    temp = await Directory.systemTemp.createTemp('rollback-practice-app-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          PracticeRecoveryHarness.channel,
          (_) async => temp.path,
        );
    AppLogService.instance.resetForTest();
    final fixture = await createShadowProcessFixture(temp.path);
    legacy = fixture['source'] as String;
    book = fixture['book'] as int;
    final job = fixture['job'] as String;
    await resumeLexiconShadowAdoptionV2(job);
    current = p.join(job, 'application.sqlite');
    database = await AppDatabaseService.openIsolated(current);
    final catalog = await LexiconApplicationCatalogV2.open(
      database,
      p.join(job, 'content'),
    );
    final template = await LexiconPackageFixture.create(
      p.join(temp.path, 'template'),
    );
    final update = await createLexiconUpdateFixture(
      p.join(temp.path, 'updated'),
      template,
      [1, 2, 3],
    );
    await catalog.updateBook(
      update.root.path,
      wordbookId: book,
      expectedGeneration: 1,
      requestId: '44444444-4444-4444-8444-444444444444',
    );
    words = database.getWordsLite(book);
    for (var i = 0; i < words.length; i++) {
      final draft = await catalog.loadEditDraft(words[i]);
      await catalog.saveOverlay(
        summary: words[i],
        expectedContentRevision: draft.upstream.revision,
        expectedOverlayVersion: draft.overlayVersion,
        operations: [
          LexiconOverlayOp.set(['lemma'], ['alpha', 'beta', 'gamma'][i]),
          LexiconOverlayOp.set(
            ['senses'],
            [
              {
                'glosses': [
                  {
                    'language': 'zh',
                    'text': ['first', 'second', 'third'][i],
                  },
                ],
              },
            ],
          ),
        ],
        eventId: 'initial-$i',
      );
    }
    snapshot = await catalog.capturePracticeContent(
      wordbookId: book,
      orderedIds: [...words.map((w) => w.id!), words.first.id!],
    );
    final canonical = LexiconWordbookRepositoryV2(
      catalog,
      presentation: () =>
          const LexiconPresentationV2(revision: 'test', fieldLabel: label),
    );
    state = _state(canonical);
    state.setUiLanguage('en');
    state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: false);
    final controller = await state.startPinnedPracticeSession(
      context: PracticeRecoveryContext.pinned(
        sessionId: 'saved',
        title: 'Rollback session',
        contentSnapshot: snapshot,
      ),
      view: view,
      pageSize: 1,
    );
    await controller.prepare();
    final answer = PracticeSessionSubmission(
      question: controller.question!,
      entry: controller.currentWord!,
      remembered: true,
      createdAt: DateTime(2026, 11, 13),
      recoveryView: view,
      contentSnapshotId: snapshot.id,
    );
    firstReceipt = answer.payload;
    await controller.submit(answer);
    await controller.close();
    await state.setPracticeRecoveryStatus('saved', 'paused');
    await state.closePracticePersistence();
    final latest = database.getWordsLiteByIds(book, [words[1].id!]).single;
    final draft = await catalog.loadEditDraft(latest);
    await catalog.saveOverlay(
      summary: latest,
      expectedContentRevision: draft.upstream.revision,
      expectedOverlayVersion: draft.overlayVersion,
      operations: [
        LexiconOverlayOp.set(['lemma'], 'live beta'),
        LexiconOverlayOp.set(
          ['senses'],
          [
            {
              'glosses': [
                {'language': 'zh', 'text': 'later meaning'},
              ],
            },
          ],
        ),
      ],
      eventId: 'after-capture',
    );
    await catalog.close();
    state.dispose();
    database.dispose();
    seal(legacy);
    seal(current);
    directory = (await createLexiconLegacyRollbackV2(
      legacyCheckpointPath: legacy,
      currentCheckpointPath: current,
      outputRoot: temp.path,
      fieldLabel: label,
    )).directory;
    await verifyLexiconLegacyRollbackV2(directory);
    await openRollback();
  }

  Future<void> openRollback() async {
    database = await AppDatabaseService.openIsolated(
      p.join(directory, 'application.sqlite'),
    );
    repository = await LexiconRollbackWordbookRepositoryV2.open(
      database,
      directory,
      presentation: () =>
          LexiconPresentationV2(revision: revision, fieldLabel: label),
    );
    state = _state(repository);
    state.setUiLanguage('en');
    state.updatePracticeSessionPreferences(showAnswerFeedbackDialog: false);
    sql = sqlite3.open(database.dbPath);
  }

  @override
  Future<void> rebuildState() async {
    await state.closePracticePersistence();
    state.dispose();
    await repository.close();
    sql.dispose();
    database.dispose();
    await openRollback();
  }

  @override
  Future<void> tearDown() async {
    await state.closePracticePersistence();
    await repository.close();
    await super.tearDown();
  }
}

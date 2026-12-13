import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_practice_content_store_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_backup_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_checkpoint_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_wal_history_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_rollback_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_runtime_selection_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_wordbook_export_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

const _editedLemma = 'edited after forward selection';

Future<void> rehearseArchivedPracticeSwitch({
  required Directory root,
  required Directory output,
  required String legacy,
  required String jobDirectory,
  required int book,
  required WordEntry first,
  required WordEntry second,
  required PracticeRecoveryContext context,
  required Map<String, Object?> view,
  required AppState Function(AppDatabaseService) practiceState,
}) async {
  final current = p.join(jobDirectory, 'application.sqlite');
  final contentRoot = p.join(jobDirectory, 'content');
  _seal(legacy);
  _seal(current);
  final legacyEvidence = await lexiconCheckpointEvidenceV2(legacy);
  final original = sqlite3.open(legacy, mode: OpenMode.readOnly);
  final originalFields = _fieldIdentities(original, first.id!);
  original.dispose();
  expect(originalFields.map((r) => r.last), contains('source_entry'));
  await File(p.join(root.path, '.practice-process-test')).create();
  final legacyContent = await Directory(
    p.join(root.path, 'legacy-content'),
  ).create();
  final selection = await LexiconRuntimeSelectionV2.open(
    root.path,
    initialDatabasePath: legacy,
    initialContentRoot: legacyContent.path,
    initialLegacyRehearsal: true,
  );
  final preview = await selection.prepareForwardRehearsal(jobDirectory);
  final forwardRequest = const Uuid().v4();
  expect(await selection.confirmForwardRehearsal(preview, forwardRequest), 2);
  expect(await selection.confirmForwardRehearsal(preview, forwardRequest), 2);
  final captureRoot = await Directory(p.join(output.path, 'w')).create();
  final owner = await selection.acquireRehearsalRuntime();
  LexiconApplicationWalCaptureV2? capture;
  late LexiconApplicationWalArchiveV2 archive;
  late List<Object?> prefix;
  try {
    final location = await selection.openLocation();
    expect(location.generation, 2);
    expect(location.databasePath, current);
    capture = await LexiconApplicationWalCaptureV2.begin(
      rehearsalRoot: root.path,
      databasePath: location.databasePath,
      outputRoot: captureRoot.path,
    );
    final runtime = await AppDatabaseService.openIsolated(
      location.databasePath,
    );
    final catalog = await LexiconApplicationCatalogV2.open(
      runtime,
      location.contentRoot,
    );
    final state = practiceState(runtime);
    try {
      LexiconPracticeContentStoreV2.capture(current, book, [first.id!]);
      final saved = await state.readPracticeRecovery(context.sessionId);
      expect(saved.cursor, 1);
      await state.commitPracticeSessionAnswer(
        submission: PracticeSessionSubmission(
          question: PracticeQuestionIdentity(
            sessionId: context.sessionId,
            index: 1,
          ),
          entry: saved.words[1],
          remembered: false,
          createdAt: DateTime.utc(2026, 11, 21),
          recoveryView: view,
          addToTask: true,
        ),
        title: context.title,
        words: saved.words,
        recoveryContext: saved.recoveryContext,
      );
      await state.setPracticeRecoveryStatus(context.sessionId, 'paused');
      final summary = runtime.getWordsLiteByIds(book, [first.id!]).single;
      final edit = await catalog.loadEditDraft(summary);
      final edited = LexiconEntryV2.fromJson({
        ...edit.current.data,
        'lemma': _editedLemma,
      });
      await catalog.saveOverlay(
        summary: summary,
        expectedContentRevision: edit.upstream.revision,
        expectedOverlayVersion: edit.overlayVersion,
        operations: LexiconOverlayV2.operationsAgainst(edit.upstream, edited),
        eventId: 'archived-practice-after-switch',
      );
      prefix = _receipts(runtime.isolatedConnection);
    } finally {
      await catalog.close();
      await state.closePracticePersistence();
      state.dispose();
      runtime.dispose();
    }
    archive = await capture.capture();
  } finally {
    capture?.close();
    owner.close();
  }
  _seal(current);
  expect(archive.commits, greaterThan(0));
  final replay = await replayLexiconApplicationWalV2(
    rehearsalRoot: root.path,
    archiveDirectory: archive.directory,
    commits: archive.commits,
    outputRoot: output.path,
  );
  final replayed = await LexiconApplicationCheckpointV2.open(
    p.join(replay, 'application.sqlite'),
  );
  try {
    expect(replayed.audit['fingerprint'], archive.terminalFingerprint);
    expect(_receipts(replayed.db), prefix);
    expect(_lemma(replayed.db, first.id!), _editedLemma);
    expect(
      replayed.db
          .select('SELECT word_id FROM v2_collection_members')
          .single['word_id'],
      second.id,
    );
    expect(
      replayed.db
          .select('SELECT cursor FROM practice_sessions')
          .single['cursor'],
      2,
    );
  } finally {
    replayed.close();
  }
  final backup = await createLexiconApplicationBackupV2(
    databasePath: current,
    contentRoot: contentRoot,
    outputRoot: output.path,
  );
  expect(backup.packageCount, 1);
  final exported = await exportLexiconWordbookV2(
    databasePath: current,
    contentRoot: contentRoot,
    wordbookId: book,
    outputRoot: output.path,
  );
  final exportedItems = await File(
    p.join(exported.directory, 'items.jsonl'),
  ).readAsLines();
  expect(exportedItems.map((line) => jsonDecode(line)['study']['local_id']), [
    second.id,
    first.id,
  ]);
  final rollback = await createLexiconLegacyRollbackV2(
    legacyCheckpointPath: legacy,
    currentCheckpointPath: current,
    outputRoot: output.path,
    fieldLabel: (key) => key,
  );
  final rollbackPreview = await selection.prepareRollbackRehearsal(
    rollback.directory,
  );
  final rollbackRequest = const Uuid().v4();
  expect(
    await selection.confirmRollbackRehearsal(rollbackPreview, rollbackRequest),
    3,
  );
  expect(
    await selection.confirmRollbackRehearsal(rollbackPreview, rollbackRequest),
    3,
  );
  final restoreOwner = await selection.acquireRehearsalRuntime();
  final restoredLocation = await selection.openLocation();
  expect(restoredLocation.generation, 3);
  expect(restoredLocation.isRollbackRehearsal, isTrue);
  final restored = await AppDatabaseService.openIsolated(
    restoredLocation.databasePath,
  );
  final legacyState = practiceState(restored);
  try {
    expect(_lemma(restored.isolatedConnection, first.id!), _editedLemma);
    expect(
      _fieldIdentities(restored.isolatedConnection, first.id!),
      originalFields,
    );
    expect(
      restored.isolatedConnection
          .select('SELECT word_id FROM lexicon_rollback_collection_members')
          .single['word_id'],
      second.id,
    );
    expect(
      restored.isolatedConnection
          .select(
            'SELECT id FROM words WHERE wordbook_id=? ORDER BY sort_index',
            [book],
          )
          .map((row) => row['id']),
      [second.id, first.id],
    );
    final checkpoint = await legacyState.readPracticeRecovery(
      context.sessionId,
    );
    expect(checkpoint.cursor, 2);
    expect(checkpoint.status, 'paused');
    expect(checkpoint.definition, context.definition);
    expect(checkpoint.answers.map((a) => a.payload), prefix);
    expect(checkpoint.words[2].toJsonMap(), first.toJsonMap());
    await legacyState.commitPracticeSessionAnswer(
      submission: PracticeSessionSubmission(
        question: PracticeQuestionIdentity(
          sessionId: context.sessionId,
          index: 2,
        ),
        entry: checkpoint.words[2],
        remembered: true,
        createdAt: DateTime.utc(2026, 11, 21),
        recoveryView: view,
      ),
      title: context.title,
      words: checkpoint.words,
      recoveryContext: checkpoint.recoveryContext,
    );
    final completed = await legacyState.readPracticeRecovery(context.sessionId);
    expect(completed.cursor, 3);
    expect(completed.status, 'completed');
    expect(completed.answers.take(2).map((a) => a.payload), prefix);
  } finally {
    await legacyState.closePracticePersistence();
    legacyState.dispose();
    restored.dispose();
    restoreOwner.close();
  }
  expect(await lexiconCheckpointEvidenceV2(legacy), legacyEvidence);
}

void _seal(String path) {
  final connection = sqlite3.open(path);
  try {
    expect(
      connection.select('PRAGMA journal_mode=DELETE').single['journal_mode'],
      'delete',
    );
  } finally {
    connection.dispose();
  }
}

List<Object?> _receipts(Database source) => source
    .select(
      'SELECT payload FROM practice_answer_receipts ORDER BY question_index',
    )
    .map((r) => r['payload'])
    .toList();

String _lemma(Database db, int id) =>
    db.select('SELECT word FROM words WHERE id=?', [id]).single['word']
        as String;

List<List<Object?>> _fieldIdentities(Database db, int wordId) => db
    .select(
      'SELECT id,field_key FROM word_fields WHERE word_id=? ORDER BY id',
      [wordId],
    )
    .map((row) => row.values.toList())
    .toList();

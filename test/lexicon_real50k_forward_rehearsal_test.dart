import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_restore_preview_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_rollback_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_checkpoint_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_wal_history_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_rollback_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_runtime_selection_v2.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'test_support/app_state_test_doubles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final configured = Platform.environment['LEXICON_REAL50K_REHEARSAL_ROOT'];
  test(
    '50k ready references switch only the owned rehearsal pointer',
    () => _confirmForward(Directory(configured!)),
    skip: configured == null ? 'requires the same-root 50k candidate' : false,
    timeout: const Timeout(Duration(minutes: 35)),
  );
  test(
    '50k selected rehearsal records the next archived answer and edit',
    () => _captureForwardWrites(Directory(configured!)),
    skip: configured == null ? 'requires the selected 50k candidate' : false,
    timeout: const Timeout(Duration(minutes: 30)),
  );
  test(
    '50k captured rehearsal replays and builds a verified rollback candidate',
    () => _replayAndBuildRollback(Directory(configured!)),
    skip: configured == null ? 'requires the archived 50k writes' : false,
    timeout: const Timeout(Duration(minutes: 80)),
  );
  test(
    '50k isolated rollback selection resumes the frozen fourth question',
    () => _selectRollback(Directory(configured!)),
    skip: configured == null ? 'requires the verified 50k rollback' : false,
    timeout: const Timeout(Duration(minutes: 55)),
  );
}

Future<void> _confirmForward(Directory rehearsal) async {
  final root = await rehearsal.resolveSymbolicLinks();
  await requireLexiconCheckpointFileV2(p.join(root, '.practice-process-test'));
  final out = p.join(root, 'rt');
  final input = await _readJson(p.join(out, 'input-evidence.json'));
  final ready = await _readJson(p.join(out, 'adoption-ready.json'));
  expect(p.equals(root, input['root'] as String), isTrue);
  expect(ready['switch_allowed'], isFalse);
  expect(ready['adopted_references'], 50000);
  expect(ready['directory'], input['candidate_directory']);
  final directory = await Directory(
    ready['directory'] as String,
  ).resolveSymbolicLinks();
  expect(p.isWithin(out, directory), isTrue);
  final candidate = await requireLexiconCheckpointFileV2(
    p.join(directory, 'application.sqlite'),
  );
  final legacy = await requireLexiconCheckpointFileV2(
    input['legacy_path'] as String,
  );
  expect(p.equals(legacy, p.join(root, 'legacy.sqlite')), isTrue);
  final snapshot = await requireLexiconCheckpointFileV2(
    input['original_legacy_snapshot'] as String,
  );
  expect(p.isWithin(out, snapshot), isTrue);
  expect(await _digest(snapshot), input['original_legacy_sha256']);
  expect(await _digest(candidate), ready['ready_sha256']);
  final wal = File('$legacy-wal');
  expect(await wal.exists() ? await wal.length() : 0, 0);
  _seal(legacy);

  final runtime = await LexiconRuntimeSelectionV2.open(
    root,
    initialDatabasePath: legacy,
    initialContentRoot: input['legacy_content_root'] as String,
    initialLegacyRehearsal: true,
  );
  final reviewPath = File(p.join(out, 'forward-review.json'));
  final Map<String, Object?> review;
  if (await reviewPath.exists()) {
    review = await _readJson(reviewPath.path);
  } else {
    final preview = await runtime.prepareForwardRehearsal(directory);
    expect(runtime.current.generation, 1);
    review = {
      'request': const Uuid().v4(),
      'legacy_sha256': preview.sourceSha256,
      'ready_sha256': preview.databaseSha256,
      'manifest_sha256': preview.manifestSha256,
    };
    await _writeJson(reviewPath, review);
  }
  expect(review['ready_sha256'], ready['ready_sha256']);
  expect(await _digest(legacy), review['legacy_sha256']);
  final preview = LexiconForwardRehearsalPreviewV2(
    directory: directory,
    expectedGeneration: 1,
    sourceSha256: review['legacy_sha256'] as String,
    databaseSha256: review['ready_sha256'] as String,
    manifestSha256: review['manifest_sha256'] as String,
  );
  final request = review['request'] as String;
  expect(await runtime.confirmForwardRehearsal(preview, request), 2);
  expect(await runtime.confirmForwardRehearsal(preview, request), 2);
  final selected = await runtime.openLocation();
  expect(selected.generation, 2);
  expect(selected.databasePath, candidate);
  expect(selected.isLegacyRehearsal || selected.isRollbackRehearsal, isFalse);
  expect(await _digest(legacy), review['legacy_sha256']);
  expect(await _digest(candidate), review['ready_sha256']);
  await _writeJson(File(p.join(out, 'forward-selection.json')), {
    ...review,
    'format': 'wordbook.real50k-forward-rehearsal.v1',
    'generation': selected.generation,
    'selected_database': selected.databasePath,
    'isolated': true,
  });
}

Future<void> _captureForwardWrites(Directory rehearsal) async {
  final root = await rehearsal.resolveSymbolicLinks();
  final out = p.join(root, 'rt');
  final input = await _readJson(p.join(out, 'input-evidence.json'));
  final evidence = await _readJson(p.join(out, 'forward-selection.json'));
  expect(evidence['generation'], 2);
  expect(
    await _digest(input['legacy_path'] as String),
    evidence['legacy_sha256'],
  );
  final runtime = await LexiconRuntimeSelectionV2.open(
    root,
    initialDatabasePath: input['legacy_path'] as String,
    initialContentRoot: input['legacy_content_root'] as String,
    initialLegacyRehearsal: true,
  );
  final journal = await Directory(p.join(out, 'wal')).create();
  final owner = await runtime.acquireRehearsalRuntime();
  LexiconApplicationWalCaptureV2? capture;
  try {
    final selected = await runtime.openLocation();
    expect(selected.generation, 2);
    expect(selected.databasePath, evidence['selected_database']);
    expect(await _digest(selected.databasePath), evidence['ready_sha256']);
    capture = await LexiconApplicationWalCaptureV2.begin(
      rehearsalRoot: root,
      databasePath: selected.databasePath,
      outputRoot: journal.path,
    );
    final changes = await _resumeAndEdit(selected, out);
    final archive = await capture.capture();
    expect(archive.commits, greaterThan(0));
    capture.close();
    capture = null;
    _seal(selected.databasePath);
    await _writeJson(File(p.join(out, 'forward-write.json')), {
      'format': 'wordbook.real50k-forward-write.v1',
      'archive': archive.directory,
      'commits': archive.commits,
      'baseline_fingerprint': archive.baselineFingerprint,
      'terminal_fingerprint': archive.terminalFingerprint,
      'application_sha256': await _digest(selected.databasePath),
      ...changes,
    });
  } finally {
    capture?.close();
    owner.close();
  }
}

Future<Map<String, Object?>> _resumeAndEdit(
  LexiconRuntimeLocationV2 selected,
  String output,
) async {
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (_) async => output);
  AppLogService.instance.resetForTest();
  final app = await AppDatabaseService.openIsolated(selected.databasePath);
  LexiconApplicationCatalogV2? catalog;
  AppState? state;
  try {
    catalog = await LexiconApplicationCatalogV2.open(app, selected.contentRoot);
    final settings = SettingsService(app);
    state = AppState(
      database: app,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(app, settings: settings),
      wordbookRepository: LexiconWordbookRepositoryV2(
        catalog,
        presentation: () => LexiconPresentationV2(
          revision: 'rehearsal',
          fieldLabel: (key) => key,
        ),
      ),
    );
    final db = app.isolatedConnection;
    final id =
        db
                .select(
                  'SELECT session_id FROM legacy_adoption_practice_sessions',
                )
                .single['session_id']
            as String;
    final resumed = await state.readPracticeRecovery(id);
    expect(resumed.words.length, 50000);
    expect(resumed.cursor, 2);
    expect(resumed.status, 'paused');
    final answer = resumed.words[2];
    final next = resumed.words[3];
    await state.commitPracticeSessionAnswer(
      submission: PracticeSessionSubmission(
        question: PracticeQuestionIdentity(sessionId: id, index: 2),
        entry: answer,
        remembered: false,
        createdAt: DateTime.now(),
        addToTask: true,
        recoveryView: resumed.view,
      ),
      title: resumed.recoveryContext.title,
      words: resumed.words,
      recoveryContext: resumed.recoveryContext,
    );
    await state.setPracticeRecoveryStatus(id, 'paused');
    final summary = app.getWordsLiteByIds(next.wordbookId, [next.id!]).single;
    final draft = await state.loadLexiconEditDraft(summary);
    const lemma = 'local edit after isolated 50k selection';
    final edited = LexiconEntryV2.fromJson({
      ...draft.current.data,
      'lemma': lemma,
    });
    await state.saveLexiconEditDraft(
      draft,
      LexiconOverlayV2.operationsAgainst(draft.upstream, edited),
      eventId: 'real50k-post-selection-edit',
    );
    final reopened = await state.loadLexiconEditDraft(summary);
    expect(reopened.current.data, edited.data);
    final receipts = db.select(
      'SELECT payload FROM practice_answer_receipts WHERE session_id=? ORDER BY question_index',
      [id],
    );
    expect(receipts.length, 3);
    expect(
      db.select('SELECT cursor FROM practice_sessions WHERE session_id=?', [
        id,
      ]).single['cursor'],
      3,
    );
    expect(
      db.select('SELECT word_id FROM v2_collection_members WHERE word_id=?', [
        answer.id,
      ]),
      hasLength(1),
    );
    return {
      'session_id': id,
      'cursor': 3,
      'task_word_id': answer.id,
      'edited_word_id': next.id,
      'current_lemma': lemma,
      'archived_next_lemma': next.word,
      'receipt_sha256': [
        for (final receipt in receipts)
          sha256.convert(utf8.encode(receipt['payload'] as String)).toString(),
      ],
    };
  } finally {
    await state?.closePracticePersistence();
    await catalog?.close();
    state?.dispose();
    app.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    messenger.setMockMethodCallHandler(channel, null);
  }
}

Future<void> _replayAndBuildRollback(Directory rehearsal) async {
  final root = await rehearsal.resolveSymbolicLinks();
  final out = p.join(root, 'rt');
  final input = await _readJson(p.join(out, 'input-evidence.json'));
  final evidence = await _readJson(p.join(out, 'forward-selection.json'));
  final writes = await _readJson(p.join(out, 'forward-write.json'));
  final runtime = await LexiconRuntimeSelectionV2.open(
    root,
    initialDatabasePath: input['legacy_path'] as String,
    initialContentRoot: input['legacy_content_root'] as String,
    initialLegacyRehearsal: true,
  );
  final selected = await runtime.openLocation();
  expect(selected.generation, 2);
  expect(selected.databasePath, evidence['selected_database']);
  expect(await _digest(selected.databasePath), writes['application_sha256']);
  expect(
    await _digest(input['legacy_path'] as String),
    evidence['legacy_sha256'],
  );
  final replayRoot = await Directory(p.join(out, 'replay')).create();
  final replay = await replayLexiconApplicationWalV2(
    rehearsalRoot: root,
    archiveDirectory: writes['archive'] as String,
    commits: writes['commits'] as int,
    outputRoot: replayRoot.path,
  );
  final replayed = await LexiconApplicationCheckpointV2.open(
    p.join(replay, 'application.sqlite'),
  );
  try {
    expect(replayed.audit['fingerprint'], writes['terminal_fingerprint']);
    _checkCapturedWrites(
      replayed.db,
      writes,
      collection: 'v2_collection_members',
    );
  } finally {
    replayed.close();
  }
  await _writeJson(File(p.join(out, 'forward-replay.json')), {
    'format': 'wordbook.real50k-forward-replay.v1',
    'directory': replay,
    'fingerprint': writes['terminal_fingerprint'],
    'commits': writes['commits'],
  });
  stdout.writeln('50k replay verified; building the isolated rollback');
  final rollback = await createLexiconLegacyRollbackV2(
    legacyCheckpointPath: input['legacy_path'] as String,
    currentCheckpointPath: selected.databasePath,
    outputRoot: out,
    fieldLabel: (key) => key,
  );
  await verifyLexiconLegacyRollbackV2(rollback.directory);
  final path = p.join(rollback.directory, 'application.sqlite');
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    _checkCapturedWrites(
      db,
      writes,
      collection: 'lexicon_rollback_collection_members',
    );
  } finally {
    db.dispose();
  }
  await _writeJson(File(p.join(out, 'rollback-ready.json')), {
    'format': 'wordbook.real50k-legacy-rollback-ready.v1',
    'directory': rollback.directory,
    'rollback_sha256': await _digest(path),
    'canonical_sha256': writes['application_sha256'],
    'isolated': true,
  });
}

void _checkCapturedWrites(
  Database db,
  Map<String, Object?> writes, {
  required String collection,
}) {
  final id = writes['session_id'];
  expect(
    db.select('SELECT cursor FROM practice_sessions WHERE session_id=?', [
      id,
    ]).single['cursor'],
    3,
  );
  final receipts = db.select(
    'SELECT payload FROM practice_answer_receipts WHERE session_id=? ORDER BY question_index',
    [id],
  );
  expect(
    receipts.map(
      (row) => sha256.convert(utf8.encode(row['payload'] as String)).toString(),
    ),
    writes['receipt_sha256'],
  );
  expect(
    db.select('SELECT word FROM words WHERE id=?', [
      writes['edited_word_id'],
    ]).single['word'],
    writes['current_lemma'],
  );
  expect(
    db.select('SELECT word_id FROM $collection WHERE word_id=?', [
      writes['task_word_id'],
    ]),
    hasLength(1),
  );
}

Future<void> _selectRollback(Directory rehearsal) async {
  final root = await rehearsal.resolveSymbolicLinks();
  final output = p.join(root, 'rt');
  final input = await _readJson(p.join(output, 'input-evidence.json'));
  final first = await _readJson(p.join(output, 'forward-selection.json'));
  final writes = await _readJson(p.join(output, 'forward-write.json'));
  final rollback = await _readJson(p.join(output, 'rollback-ready.json'));
  expect(rollback['isolated'], isTrue);
  expect(rollback['canonical_sha256'], writes['application_sha256']);
  final legacy = input['legacy_path'] as String;
  expect(await _digest(legacy), first['legacy_sha256']);
  final runtime = await LexiconRuntimeSelectionV2.open(
    root,
    initialDatabasePath: legacy,
    initialContentRoot: input['legacy_content_root'] as String,
    initialLegacyRehearsal: true,
  );
  final directory = rollback['directory'] as String;
  final preview = await runtime.prepareRollbackRehearsal(directory);
  expect(preview.sourceSha256, writes['application_sha256']);
  expect(preview.databaseSha256, rollback['rollback_sha256']);
  final request = const Uuid().v4();
  expect(await runtime.confirmRollbackRehearsal(preview, request), 3);
  expect(await runtime.confirmRollbackRehearsal(preview, request), 3);
  final owner = await runtime.acquireRehearsalRuntime();
  late final LexiconRuntimeLocationV2 selected;
  try {
    selected = await runtime.openLocation();
    expect(selected.generation, 3);
    expect(selected.isRollbackRehearsal, isTrue);
    expect(selected.databasePath, p.join(directory, 'application.sqlite'));
    await _resumeAfterRollback(selected, writes, output);
  } finally {
    owner.close();
  }
  _seal(selected.databasePath);
  expect(await _digest(legacy), first['legacy_sha256']);
  expect(
    await _digest(first['selected_database'] as String),
    writes['application_sha256'],
  );
  await _writeJson(File(p.join(output, 'rollback-selection.json')), {
    'format': 'wordbook.real50k-rollback-selection.v1',
    'request': request,
    'generation': 3,
    'database': selected.databasePath,
    'database_sha256': await _digest(selected.databasePath),
    'cursor': 4,
    'original_receipts_sha256': writes['receipt_sha256'],
  });
}

Future<void> _resumeAfterRollback(
  LexiconRuntimeLocationV2 selected,
  Map<String, Object?> prior,
  String output,
) async {
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (_) async => output);
  AppLogService.instance.resetForTest();
  final app = await AppDatabaseService.openIsolated(selected.databasePath);
  LexiconRollbackWordbookRepositoryV2? repository;
  AppState? state;
  try {
    repository = await LexiconRollbackWordbookRepositoryV2.open(
      app,
      p.dirname(selected.databasePath),
      presentation: () => LexiconPresentationV2(
        revision: 'rehearsal',
        fieldLabel: (key) => key,
      ),
    );
    final settings = SettingsService(app);
    state = AppState(
      database: app,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(app, settings: settings),
      wordbookRepository: repository,
    );
    _checkCapturedWrites(
      app.isolatedConnection,
      prior,
      collection: 'lexicon_rollback_collection_members',
    );
    final id = prior['session_id'] as String;
    final session = await state.readPracticeRecovery(id);
    expect(session.words.length, 50000);
    expect(session.cursor, 3);
    expect(session.status, 'paused');
    final next = session.words[3];
    expect(next.id, prior['edited_word_id']);
    expect(next.word, prior['archived_next_lemma']);
    await state.commitPracticeSessionAnswer(
      submission: PracticeSessionSubmission(
        question: PracticeQuestionIdentity(sessionId: id, index: 3),
        entry: next,
        remembered: true,
        createdAt: DateTime.now(),
        recoveryView: session.view,
      ),
      title: session.recoveryContext.title,
      words: session.words,
      recoveryContext: session.recoveryContext,
    );
    await state.setPracticeRecoveryStatus(id, 'paused');
    final saved = await state.readPracticeRecovery(id);
    expect(saved.cursor, 4);
    expect(saved.definition, session.definition);
    expect(
      saved.answers
          .take(3)
          .map((a) => sha256.convert(utf8.encode(a.payload)).toString()),
      prior['receipt_sha256'],
    );
  } finally {
    await state?.closePracticePersistence();
    await repository?.close();
    state?.dispose();
    app.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    messenger.setMockMethodCallHandler(channel, null);
  }
}

void _seal(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readWrite);
  try {
    expect(
      db.select('PRAGMA journal_mode=DELETE').single['journal_mode'],
      'delete',
    );
  } finally {
    db.dispose();
  }
}

Future<String> _digest(String path) async =>
    (await lexiconCheckpointEvidenceV2(path))['sha256'] as String;

Future<Map<String, Object?>> _readJson(String path) async =>
    (jsonDecode(
              await File(
                await requireLexiconCheckpointFileV2(path),
              ).readAsString(),
            )
            as Map)
        .cast<String, Object?>();

Future<void> _writeJson(File file, Map<String, Object?> value) async {
  final pending = File('${file.path}.${const Uuid().v4()}.tmp');
  await pending.writeAsString(
    const JsonEncoder.withIndent('  ').convert(value),
    flush: true,
  );
  await pending.rename(file.path);
}

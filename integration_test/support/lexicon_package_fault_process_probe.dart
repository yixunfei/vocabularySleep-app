import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_book_update_preview_v2.dart';
import 'package:vocabulary_sleep_app/src/models/pinned_practice_outcome.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'lexicon_package_fault_fixture.dart';
import 'lexicon_runtime_session.dart';

const _sessionId = 'native-package-fault';

Future<void> runLexiconPackageFaultProbe(
  String phase,
  String root,
  String seed,
  LexiconRuntimeSession session,
  AppState state,
) async {
  final output = File(p.join(root, 'package-fault-$phase.json'));
  expect(await output.exists(), isFalse);
  final proof = switch (phase) {
    'reject' => await _rejectAndRetry(root, seed, session, state),
    'reopen' => await _reopenAndResume(root, session, state),
    _ => throw ArgumentError('Unknown package fault phase: $phase'),
  };
  await output.writeAsString(
    jsonEncode({'pid': pid, 'platform': Platform.operatingSystem, ...proof}),
    flush: true,
  );
}

Future<Map<String, Object?>> _rejectAndRetry(
  String root,
  String seed,
  LexiconRuntimeSession session,
  AppState state,
) async {
  final book = state.selectedWordbook!.id;
  expect(state.lexiconBookGeneration(book), 1);
  expect(state.words, hasLength(47));
  final ids = state.words.map((entry) => entry.id!).toList();
  final studies = state.words.map((entry) => entry.entryUid).toList();
  final before = await state.wordDetailsForEntry(state.words.first);
  expect(before.word, 'vacation');
  expect(before.meaning, isNot(faultProbeUpdatedGloss));
  final snapshot = await state.capturePinnedPracticeContent(
    wordbookId: book,
    orderedIds: ids.take(2).toList(),
  );
  await state.launchPinnedPracticeSession(
    context: PracticeRecoveryContext.pinned(
      sessionId: _sessionId,
      title: 'Native package integrity probe',
      contentSnapshot: snapshot,
    ),
    view: const PracticeSessionPreferences().toJsonMap(),
  );
  await _continuePractice(state, 0, before.meaning);
  final request = const Uuid().v4();
  final update = await buildFaultProbeUpdate(
    seed,
    p.join(root, 'valid-update'),
  );
  final (preview, failures) = await _exercisePackageFailures(
    root,
    update,
    request,
    session,
    state,
  );
  expect(preview.expectedGeneration, 1);
  expect(preview.itemCount, 47);
  expect(preview.reused, 47);
  expect(preview.changed, 1);
  final result = await state.updateLexiconBook(
    preview.directory,
    wordbookId: book,
    expectedGeneration: 1,
    expectedPackageId: preview.packageId,
    requestId: request,
  );
  expect(result.alreadyApplied, isFalse);
  expect(result.generation, 2);
  expect(state.lexiconBookGeneration(book), 2);
  expect(state.words.map((word) => word.id).toList(), ids);
  expect(state.words.map((word) => word.entryUid).toList(), studies);
  expect(
    (await state.wordDetailsForEntry(state.words.first)).meaning,
    faultProbeUpdatedGloss,
  );
  final checkpoint = await state.readPinnedPracticeRecovery(_sessionId);
  expect(checkpoint.cursor, 1);
  expect(checkpoint.contentSnapshot.id, snapshot.id);
  final pinned = await state.readPinnedPracticeOutcomeEntries(
    checkpoint,
    PinnedPracticeSubset.all,
    limit: 1,
  );
  expect(pinned.single.meaning, before.meaning);
  expect(session.database.getWordMemoryProgress(ids.first)!.timesCorrect, 1);
  final persisted = _catalogProof(session.database.dbPath);
  return {
    'databasePath': session.database.dbPath,
    'wordbookId': book,
    'wordIds': ids,
    'studyIds': studies,
    'snapshotId': snapshot.id,
    'cursor': checkpoint.cursor,
    'request': request,
    'packageId': preview.packageId,
    'reviewedDirectory': preview.directory,
    'oldGloss': before.meaning,
    'pinnedGloss': pinned.single.meaning,
    'newGloss': faultProbeUpdatedGloss,
    'failures': failures,
    'catalog': persisted,
  };
}

Future<(LexiconBookUpdatePreviewV2, List<String>)> _exercisePackageFailures(
  String root,
  String update,
  String request,
  LexiconRuntimeSession session,
  AppState state,
) async {
  final book = state.selectedWordbook!.id;
  final stateBefore = _catalogProof(session.database.dbPath);
  final registered = Directory(p.join(root, 'content', 'versions'));
  final filesBefore = await _versionFiles(registered.path);
  final failedChunk = await copyFaultProbePackage(
    update,
    p.join(root, 'bad-chunk'),
  );
  await changeFaultProbeBytes(p.join(failedChunk, 'entries-00000.jsonl.gz'));
  const badDigest = 'Package payload integrity';
  await expectLater(
    state.previewLexiconBookUpdate(failedChunk, wordbookId: book),
    _formatError(badDigest),
  );
  expect(await _versionFiles(registered.path), filesBefore);
  expect(_catalogProof(session.database.dbPath), stateBefore);

  final failedSqlite = await copyFaultProbePackage(
    update,
    p.join(root, 'bad-sqlite'),
  );
  await createFaultProbeSqliteDivergence(failedSqlite);
  const badParity = 'Package SQLite/JSONL parity';
  await expectLater(
    state.updateLexiconBook(
      failedSqlite,
      wordbookId: book,
      expectedGeneration: 1,
      requestId: request,
    ),
    _formatError(badParity),
  );
  expect(await _versionFiles(registered.path), filesBefore);
  expect(_catalogProof(session.database.dbPath), stateBefore);

  final preview = await state.previewLexiconBookUpdate(
    update,
    wordbookId: book,
  );
  final reviewed = File(p.join(preview.directory, 'entries-00000.jsonl.gz'));
  final previewFiles = await _versionFiles(registered.path);
  final original = await changeFaultProbeBytes(reviewed.path);
  try {
    await expectLater(
      state.updateLexiconBook(
        preview.directory,
        wordbookId: book,
        expectedGeneration: 1,
        expectedPackageId: preview.packageId,
        requestId: request,
      ),
      _formatError(badDigest),
    );
    expect(_catalogProof(session.database.dbPath), stateBefore);
    expect(state.lexiconBookGeneration(book), 1);
    expect(state.lexiconBookUpdateActive, isFalse);
    expect(state.words, hasLength(47));
    expect((await state.readPinnedPracticeRecovery(_sessionId)).cursor, 1);
  } finally {
    await reviewed.writeAsBytes(original, flush: true);
  }
  expect(await _versionFiles(registered.path), previewFiles);
  return (preview, [badDigest, badParity, badDigest]);
}

Future<Map<String, Object?>> _reopenAndResume(
  String root,
  LexiconRuntimeSession session,
  AppState state,
) async {
  final before =
      jsonDecode(
            await File(
              p.join(root, 'package-fault-reject.json'),
            ).readAsString(),
          )
          as Map<String, dynamic>;
  expect(pid, isNot(before['pid']));
  final book = state.selectedWordbook!.id;
  expect(book, before['wordbookId']);
  expect(session.database.dbPath, before['databasePath']);
  expect(state.lexiconBookGeneration(book), 2);
  expect(state.words.map((word) => word.id).toList(), before['wordIds']);
  expect(state.words.map((word) => word.entryUid).toList(), before['studyIds']);
  expect(
    (await state.wordDetailsForEntry(state.words.first)).meaning,
    faultProbeUpdatedGloss,
  );
  expect(_catalogProof(session.database.dbPath), before['catalog']);
  final receipt = await state.updateLexiconBook(
    before['reviewedDirectory'] as String,
    wordbookId: book,
    expectedGeneration: 1,
    expectedPackageId: before['packageId'] as String,
    requestId: before['request'] as String,
  );
  expect(receipt.alreadyApplied, isTrue);
  expect(receipt.generation, 2);
  expect(_catalogProof(session.database.dbPath), before['catalog']);
  final restored = await state.readPinnedPracticeRecovery(_sessionId);
  final pinned = await state.readPinnedPracticeOutcomeEntries(
    restored,
    PinnedPracticeSubset.all,
    limit: 1,
  );
  expect(pinned.single.meaning, before['oldGloss']);
  await _continuePractice(state, 1, null);
  final checkpoint = await state.readPinnedPracticeRecovery(_sessionId);
  expect(checkpoint.cursor, 2);
  expect(checkpoint.contentSnapshot.id, before['snapshotId']);
  for (final id in (before['wordIds'] as List).take(2).cast<int>()) {
    expect(session.database.getWordMemoryProgress(id)!.timesCorrect, 1);
  }
  return {
    'databasePath': session.database.dbPath,
    'wordbookId': book,
    'generation': receipt.generation,
    'requestReplayed': receipt.alreadyApplied,
    'cursorAtOpen': 1,
    'cursor': checkpoint.cursor,
    'snapshotId': checkpoint.contentSnapshot.id,
    'pinnedGloss': pinned.single.meaning,
    'catalog': _catalogProof(session.database.dbPath),
  };
}

Future<void> _continuePractice(
  AppState state,
  int cursor,
  String? meaning,
) async {
  final controller = await state.openPinnedPracticeSession(_sessionId);
  try {
    await controller.prepare();
    expect(controller.checkpoint.cursor, cursor);
    if (meaning != null) expect(controller.currentWord!.meaning, meaning);
    await controller.submit(
      PracticeSessionSubmission(
        question: controller.question!,
        entry: controller.currentWord!,
        remembered: true,
        createdAt: DateTime.now(),
        recoveryView: controller.checkpoint.view,
        contentSnapshotId: controller.checkpoint.contentSnapshot.id,
      ),
    );
    expect(controller.checkpoint.cursor, cursor + 1);
  } finally {
    await controller.close();
  }
}

Matcher _formatError(String message) => throwsA(
  isA<FormatException>().having((error) => error.message, 'message', message),
);

Future<Map<String, String>> _versionFiles(String root) async {
  final files = <String, String>{};
  await for (final entity in Directory(root).list(recursive: true)) {
    if (entity is File) {
      files[p.relative(entity.path, from: root)] =
          (await sha256.bind(entity.openRead()).first).toString();
    }
  }
  return files;
}

Map<String, Object?> _catalogProof(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    final tables = <String, Object?>{};
    for (final name in [
      'v2_app_books',
      'v2_app_import_jobs',
      'v2_app_import_rows',
      'v2_app_retired_words',
      'v2_app_updates',
      'v2_app_word_refs',
      'v2_content_packages',
      'v2_active_content',
      'v2_study_items',
      'v2_practice_content_snapshots',
      'v2_practice_content_items',
      'practice_sessions',
      'practice_answer_receipts',
      'word_memory_events',
    ]) {
      final rows = db.select('SELECT * FROM $name').map(jsonEncode).toList()
        ..sort();
      tables[name] = {
        'rows': rows.length,
        'sha256': sha256.convert(utf8.encode(jsonEncode(rows))).toString(),
      };
    }
    return tables;
  } finally {
    db.dispose();
  }
}

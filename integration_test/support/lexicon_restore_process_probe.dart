import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_backup_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'lexicon_runtime_session.dart';

const _sessionId = 'native-restore-process';
const _setting = 'nativeRestoreProbe';

/// Only invoked by the explicitly isolated integration target. No mock writer,
/// backup repository, or playback service replaces the application dependencies.
Future<void> runLexiconRestoreProcessProbe(
  String phase,
  String root,
  LexiconRuntimeSession session,
  AppState state,
) async {
  if (phase == 'prepare') {
    await _prepare(root, session, state);
  } else if (phase == 'verify' || phase == 'verify_again') {
    await _verify(phase, root, session, state);
  } else {
    throw ArgumentError('Unknown isolated restore phase: $phase');
  }
}

Future<void> _answer(AppState state, int cursor) async {
  final controller = await state.openPinnedPracticeSession(_sessionId);
  try {
    await controller.prepare();
    expect(controller.checkpoint.cursor, cursor);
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

Future<void> _prepare(
  String root,
  LexiconRuntimeSession session,
  AppState state,
) async {
  final evidence = File(p.join(root, 'restore-prepare.json'));
  if (await evidence.exists()) {
    throw StateError('Do not rerun preparation');
  }
  expect(session.runtimeSelection.current.generation, 1);
  expect(state.words.length, greaterThanOrEqualTo(2));
  final words = state.words.take(2).toList();
  final snapshot = await state.capturePinnedPracticeContent(
    wordbookId: state.selectedWordbook!.id,
    orderedIds: words.map((word) => word.id!).toList(),
  );
  await state.launchPinnedPracticeSession(
    context: PracticeRecoveryContext.pinned(
      sessionId: _sessionId,
      title: 'Native restore process probe',
      contentSnapshot: snapshot,
    ),
    view: const PracticeSessionPreferences().toJsonMap(),
  );
  await _answer(state, 0);
  session.database.setSetting(_setting, 'saved');
  final output = await Directory(p.join(root, 'portable')).create();
  final backup = await state.backupLexiconApplication(output.path);
  final preview = await state.previewLexiconApplicationRestore(
    backup.directory,
  );
  expect(session.runtimeSelection.current.generation, 1);
  await _answer(state, 1);
  session.database.setSetting(_setting, 'current');
  final request = const Uuid().v4();
  await state.confirmLexiconApplicationRestore(preview, request);
  expect(state.lexiconRestartRequired, true);
  final location = session.runtimeSelection.current;
  expect(location.generation, 2);
  expect(location.databasePath, isNot(session.database.dbPath));
  final safety = (await Directory(
    session.runtimeSelection.safetyRoot,
  ).list().toList()).whereType<Directory>().single;
  await verifyLexiconApplicationBackupV2(safety.path);
  _checkStoredState(p.join(safety.path, 'application.sqlite'), 'current', 2);
  await evidence.writeAsString(
    jsonEncode({
      'pid': pid,
      'phase': 'prepare',
      'platform': Platform.operatingSystem,
      'originalDatabase': session.database.dbPath,
      'selectedDatabase': location.databasePath,
      'generation': location.generation,
      'request': request,
      'backupDirectory': backup.directory,
      'safetyDirectory': safety.path,
      'wordIds': words.map((word) => word.id).toList(),
      'studyIds': words.map((word) => word.entryUid).toList(),
      'words': state.words.length,
      'snapshotId': snapshot.id,
      'previewDatabaseSha256': preview.databaseSha256,
      'savedCursor': 1,
      'originalCursor': 2,
      'restartRequired': state.lexiconRestartRequired,
    }),
  );
}

Future<void> _verify(
  String phase,
  String root,
  LexiconRuntimeSession session,
  AppState state,
) async {
  final expected =
      jsonDecode(
            await File(p.join(root, 'restore-prepare.json')).readAsString(),
          )
          as Map;
  expect(pid, isNot(expected['pid']));
  expect(session.database.dbPath, expected['selectedDatabase']);
  expect(session.runtimeSelection.current.generation, 2);
  expect(state.lexiconRestartRequired, false);
  expect(state.words.length, expected['words']);
  expect(state.words.take(2).map((w) => w.id).toList(), expected['wordIds']);
  expect(
    state.words.take(2).map((w) => w.entryUid).toList(),
    expected['studyIds'],
  );
  final cursor = phase == 'verify' ? 1 : 2;
  _checkStoredState(session.database.dbPath, 'saved', cursor);
  _checkStoredState(expected['originalDatabase'] as String, 'current', 2);
  _checkStoredState(
    p.join(expected['safetyDirectory'] as String, 'application.sqlite'),
    'current',
    2,
  );
  final checkpoint = await state.readPinnedPracticeRecovery(_sessionId);
  expect(checkpoint.cursor, cursor);
  expect(checkpoint.contentSnapshot.id, expected['snapshotId']);
  final ids = (expected['wordIds'] as List).cast<int>();
  expect(session.database.getWordMemoryProgress(ids.first)!.timesCorrect, 1);
  expect(
    session.database.getWordMemoryProgress(ids.last)?.timesCorrect ?? 0,
    cursor - 1,
  );
  if (phase == 'verify') {
    await _answer(state, 1);
  } else {
    final second =
        jsonDecode(
              await File(p.join(root, 'restore-verify.json')).readAsString(),
            )
            as Map;
    expect(pid, isNot(second['pid']));
  }
  await state.closePracticePersistence();
  _checkStoredState(session.database.dbPath, 'saved', 2);
  await File(p.join(root, 'restore-$phase.json')).writeAsString(
    jsonEncode({
      'pid': pid,
      'phase': phase,
      'databasePath': session.database.dbPath,
      'generation': session.runtimeSelection.current.generation,
      'words': state.words.length,
      'cursorAtOpen': cursor,
      'cursorAtExit': 2,
      'firstCorrect': session.database
          .getWordMemoryProgress(ids.first)!
          .timesCorrect,
      'secondCorrect': session.database
          .getWordMemoryProgress(ids.last)!
          .timesCorrect,
      'originalAndSafetyRetained': true,
      'integrity': 'ok',
      'foreignKeyErrors': 0,
    }),
  );
}

void _checkStoredState(String databasePath, String setting, int cursor) {
  final db = sqlite3.open(databasePath, mode: OpenMode.readOnly);
  try {
    expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    expect(
      db.select('SELECT value FROM settings WHERE key=?', [
        _setting,
      ]).single['value'],
      setting,
    );
    expect(
      db.select('SELECT cursor FROM practice_sessions WHERE session_id=?', [
        _sessionId,
      ]).single['cursor'],
      cursor,
    );
  } finally {
    db.dispose();
  }
}

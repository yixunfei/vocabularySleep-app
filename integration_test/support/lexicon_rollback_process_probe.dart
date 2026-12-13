import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_checkpoint_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_historical_application_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'lexicon_rollback_process_fixture.dart';

File rollbackEvidenceFile(String root, String phase) =>
    File(p.join(root, 'rollback-$phase.json'));

Future<Map<String, Object?>> readRollbackEvidence(File file) async {
  if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file ||
      await file.length() > 64 * 1024) {
    throw StateError('A regular evidence file is required');
  }
  return (jsonDecode(await file.readAsString()) as Map).cast<String, Object?>();
}

Future<String> checkedRollbackPath(
  String root,
  Object? path, {
  bool directory = false,
}) async {
  if (path is! String || !p.isAbsolute(path) || !p.isWithin(root, path)) {
    throw StateError('Fixture path must be inside the marked test root');
  }
  final kind = await FileSystemEntity.type(path, followLinks: false);
  final String resolved;
  if (directory && kind == FileSystemEntityType.directory) {
    resolved = await Directory(path).resolveSymbolicLinks();
  } else if (!directory && kind == FileSystemEntityType.file) {
    resolved = await File(path).resolveSymbolicLinks();
  } else {
    throw StateError('Unexpected fixture path type');
  }
  if (!p.equals(path, resolved) || !p.isWithin(root, resolved)) {
    throw StateError('Fixture path is redirected');
  }
  return resolved;
}

Future<void> assertRollbackFixtureFiles(
  String root,
  Map<String, Object?> fixture,
) async {
  expect(fixture['format'], 'lexicon.rollback-native-fixture.v1');
  final candidate = await checkedRollbackPath(
    root,
    fixture['candidate'],
    directory: true,
  );
  final files = {
    'legacySha256': fixture['legacy'],
    'canonicalSha256': fixture['canonical'],
    'frozenSha256': p.join(candidate, 'practice.sqlite'),
  };
  for (final file in files.entries) {
    final path = await checkedRollbackPath(root, file.value);
    expect(await rollbackFileSha256(path), fixture[file.key], reason: file.key);
  }
  for (final name in ['legacy', 'canonical']) {
    final archive = await checkedRollbackPath(
      root,
      p.join(candidate, '$name.sqlite'),
    );
    expect(await rollbackFileSha256(archive), fixture['${name}Sha256']);
  }
  final historical = fixture['historical'] as Map?;
  if (historical != null) {
    final tagged = await checkedRollbackPath(root, historical['tagged']);
    final directory = await checkedRollbackPath(
      root,
      historical['snapshotDirectory'],
      directory: true,
    );
    final verified = await verifyLexiconHistoricalApplicationV2(
      rehearsalRoot: p.dirname(tagged),
      directory: directory,
    );
    expect(verified.sourceVersion, historical['sourceVersion']);
    expect(
      await lexiconCheckpointEvidenceV2(tagged),
      historical['taggedEvidence'],
    );
    expect(
      await lexiconCheckpointEvidenceV2(verified.databasePath),
      historical['upgradedEvidence'],
    );
    final ambient = historical['ambient'] as Map?;
    if (ambient != null) {
      final audio = await checkedRollbackPath(root, ambient['path']);
      expect(await lexiconCheckpointEvidenceV2(audio), {
        'bytes': ambient['bytes'],
        'sha256': ambient['sha256'],
      });
    }
  }
}

Future<void> answerRollbackProcessQuestion(
  AppState state,
  String session,
  int cursor, {
  required String word,
  bool task = false,
  bool pause = false,
}) async {
  final controller = await state.openPinnedPracticeSession(
    session,
    pageSize: 1,
  );
  try {
    expect(controller.checkpoint.cursor, cursor);
    await controller.resume();
    expect(controller.currentWord?.word, word);
    await controller.submit(
      PracticeSessionSubmission(
        question: controller.question!,
        entry: controller.currentWord!,
        remembered: !task,
        addToTask: task,
        createdAt: DateTime.now(),
        recoveryView: controller.checkpoint.view,
        contentSnapshotId: controller.checkpoint.contentSnapshot.id,
      ),
    );
    expect(controller.checkpoint.cursor, cursor + 1);
    if (pause) await controller.pause();
  } finally {
    await controller.close();
  }
}

Future<void> driveRollbackProcess(
  String phase,
  AppState state,
  AppDatabaseService database,
  Map<String, Object?> fixture,
) async {
  final book = state.wordbooks.singleWhere((b) => b.id == fixture['bookId']);
  await state.selectWordbook(book);
  await state.loadSelectedWordbook();
  final ids = (fixture['wordIds'] as List).cast<int>();
  expect(state.words.map((word) => word.id), ids);
  expect(state.words.last.word, liveSecondWord);
  final historical = await state.readPinnedPracticeRecovery(
    historicalSessionId,
  );
  final cursor = phase == 'verify' ? 2 : 1;
  expect(historical.cursor, cursor);
  expect(historical.status, cursor == 1 ? 'paused' : 'completed');
  expect(historical.contentSnapshot.id, fixture['historicalSnapshot']);
  final receipts = await state.readPinnedPracticeAnswers(historical);
  expect(
    sha256.convert(utf8.encode(receipts.first.payload)).toString(),
    fixture['historicalReceiptSha256'],
  );

  if (phase == 'prepare') {
    final pin = await state.capturePinnedPracticeContent(
      wordbookId: book.id,
      orderedIds: ids,
    );
    await state.launchPinnedPracticeSession(
      context: PracticeRecoveryContext.pinned(
        sessionId: freshSessionId,
        title: 'Fresh rollback practice',
        contentSnapshot: pin,
      ),
      view: rollbackView,
    );
    await answerRollbackProcessQuestion(
      state,
      freshSessionId,
      0,
      word: 'personal-0',
      pause: true,
    );
  } else {
    final fresh = await state.readPinnedPracticeRecovery(freshSessionId);
    expect(fresh.cursor, cursor);
    expect(fresh.status, cursor == 1 ? 'paused' : 'completed');
    if (phase == 'resume') {
      await answerRollbackProcessQuestion(
        state,
        historicalSessionId,
        1,
        word: historicalSecondWord,
      );
      await answerRollbackProcessQuestion(
        state,
        freshSessionId,
        1,
        word: liveSecondWord,
        task: true,
      );
    }
    final freshResult = await state.readPinnedPracticeOutcome(
      await state.readPinnedPracticeRecovery(freshSessionId),
    );
    expect(freshResult.uniqueCount, 2);
    expect(freshResult.rememberedCount, 1);
    final task = database.getSpecialWordbook('task')!;
    expect(database.getWordsLite(task.id).single.id, ids.last);
  }
}

Map<String, Object?> inspectClosedRollbackDatabase(
  String path,
  String phase,
  Map<String, Object?> fixture,
) {
  final database = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    final historical = fixture['historical'] as Map?;
    final ambient = historical?['ambient'] as Map?;
    if (ambient != null) {
      final sound = database
          .select(
            "SELECT id, relative_path, file_path FROM downloaded_ambient_sounds WHERE sound_id='offline-ambient'",
          )
          .single;
      expect(sound.values, [63, 'tone.wav', ambient['path']]);
    }
    final cursor = phase == 'prepare' ? 1 : 2;
    expect(
      database.select('PRAGMA integrity_check').single.values.single,
      'ok',
    );
    expect(database.select('PRAGMA foreign_key_check'), isEmpty);
    expect(database.select('SELECT 1 FROM practice_writer_lease'), isEmpty);
    expect(database.select('SELECT 1 FROM practice_task_outbox'), isEmpty);
    final taskWordIds = database
        .select('''SELECT m.word_id FROM lexicon_rollback_collection_members m
      JOIN wordbooks b ON b.id=m.collection_wordbook_id
      WHERE b.path='builtin:task' ORDER BY m.word_id''')
        .map((row) => row['word_id'])
        .toList();
    expect(
      taskWordIds,
      cursor == 1 ? isEmpty : [(fixture['wordIds'] as List).last],
    );
    expect(
      database.select('SELECT 1 FROM word_memory_events'),
      hasLength(cursor * 2),
    );
    final rows = database.select('''SELECT s.session_id,s.cursor,r.status
      FROM practice_sessions s JOIN practice_session_recovery r USING(session_id)
      ORDER BY s.session_id''');
    expect(rows.map((row) => row['session_id']), [
      freshSessionId,
      historicalSessionId,
    ]);
    expect(rows.map((row) => row['cursor']), [cursor, cursor]);
    expect(
      rows.map((row) => row['status']),
      List.filled(2, cursor == 1 ? 'paused' : 'completed'),
    );
    final receipts = database.select(
      '''SELECT session_id,question_index,payload FROM practice_answer_receipts
      ORDER BY session_id,question_index''',
    );
    expect(receipts, hasLength(cursor * 2));
    final hashes = <String, String>{};
    for (final row in receipts) {
      final payload = row['payload'] as String;
      final reference = (jsonDecode(payload) as Map)['contentReference'] as Map;
      final fresh = row['session_id'] == freshSessionId;
      expect(
        reference['schema'],
        fresh ? 'lexicon.legacy.ref.v1' : 'lexicon.ref.v2',
      );
      hashes["${row['session_id']}/${row['question_index']}"] = sha256
          .convert(utf8.encode(payload))
          .toString();
    }
    expect(
      hashes['$historicalSessionId/0'],
      fixture['historicalReceiptSha256'],
    );
    return {
      'pid': pid,
      'phase': phase,
      'platform': Platform.operatingSystem,
      'executable': Platform.resolvedExecutable,
      'candidate': fixture['candidate'],
      'wordIds': fixture['wordIds'],
      'sessions': rows.map((row) => Map<String, Object?>.from(row)).toList(),
      'receiptSha256': hashes,
      'wordMemoryEvents': cursor * 2,
      'integrity': 'ok',
      'writerLeaseCount': 0,
      'outboxCount': 0,
      'taskWordIds': taskWordIds,
      'legacySha256': fixture['legacySha256'],
      'canonicalSha256': fixture['canonicalSha256'],
      'frozenSha256': fixture['frozenSha256'],
    };
  } finally {
    database.dispose();
  }
}

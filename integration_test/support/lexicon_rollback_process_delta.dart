import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_delta_v2.dart';

import 'lexicon_rollback_process_fixture.dart';
import 'lexicon_rollback_process_probe.dart';

/// Copy the closed application's exact pages, including stable row identities.
Future<Map<String, Object?>> checkpointRollbackProcess(
  String root,
  String path,
  String phase,
) async {
  final checkpoint = File(p.join(root, 'rollback-$phase.sqlite'));
  await checkpoint.create(exclusive: true);
  final source = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    final copy = sqlite3.open(checkpoint.path, mode: OpenMode.readWrite);
    try {
      await source.backup(copy, nPage: -1).drain<void>();
      expect(
        copy.select('PRAGMA journal_mode=DELETE').single['journal_mode'],
        'delete',
      );
      expect(copy.select('PRAGMA integrity_check').single.values.single, 'ok');
    } finally {
      copy.dispose();
    }
  } finally {
    source.dispose();
  }
  return {
    'path': checkpoint.path,
    'sha256': await rollbackFileSha256(checkpoint.path),
  };
}

Future<String> checkRollbackProcessCheckpoint(
  String root,
  Object? value,
) async {
  final checkpoint = value as Map;
  final path = await checkedRollbackPath(root, checkpoint['path']);
  expect(await rollbackFileSha256(path), checkpoint['sha256']);
  return path;
}

Future<Map<String, Object?>> replayRollbackProcessDelta(
  String root,
  Map<String, Object?> fixture,
  Map<String, Object?> prepared,
  Map<String, Object?> resumed,
) async {
  final before = await checkRollbackProcessCheckpoint(
    root,
    prepared['checkpoint'],
  );
  final after = await checkRollbackProcessCheckpoint(
    root,
    resumed['checkpoint'],
  );
  final outputs = await Directory(p.join(root, 'deltas')).create();
  final delta = await createLexiconApplicationDeltaV2(
    beforePath: before,
    afterPath: after,
    outputRoot: outputs.path,
  );
  expect(delta.changedTables, greaterThan(0));
  final replayed = <String, Object?>{};
  for (final reverse in [false, true]) {
    final result = await replayLexiconApplicationDeltaV2(
      deltaDirectory: delta.directory,
      sourcePath: reverse ? after : before,
      outputRoot: outputs.path,
      reverse: reverse,
    );
    final expected = reverse ? prepared : resumed;
    final proof = inspectClosedRollbackDatabase(
      p.join(result, 'application.sqlite'),
      reverse ? 'prepare' : 'resume',
      fixture,
    );
    expect(proof['sessions'], expected['sessions']);
    expect(proof['receiptSha256'], expected['receiptSha256']);
    expect(proof['taskWordIds'], expected['taskWordIds']);
    replayed[reverse ? 'reverse' : 'forward'] = {
      'directory': result,
      'sessions': proof['sessions'],
      'wordMemoryEvents': proof['wordMemoryEvents'],
      'taskWordIds': proof['taskWordIds'],
    };
  }
  await checkRollbackProcessCheckpoint(root, prepared['checkpoint']);
  await checkRollbackProcessCheckpoint(root, resumed['checkpoint']);
  return {
    'directory': delta.directory,
    'changedTables': delta.changedTables,
    'beforeFingerprint': delta.before,
    'afterFingerprint': delta.after,
    ...replayed,
  };
}

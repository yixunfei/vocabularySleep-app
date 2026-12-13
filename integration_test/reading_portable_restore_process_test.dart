import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';

import 'support/lexicon_runtime_session.dart';
import 'support/practice_process_sandbox.dart';

const _target = StudySenseSnapshot(
  wordbookId: 17,
  identity: 'restore:platform',
  senseIndex: 0,
  word: 'platform',
  meaning: 'a place to board a train',
  language: 'en',
);
const _title = 'Boarding notice';
const _materialId = '955894ac-24f9-40ed-8fb1-9ef43d199f88';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('restore reading material and local draft across restart', (
    tester,
  ) async {
    if (!Platform.isAndroid || !kProfileMode) {
      throw StateError('Use an isolated Android Profile build');
    }
    final sandbox = PracticeProcessSandbox.open();
    final root = sandbox.root.path;
    final phase = File(p.join(root, 'reading-phase')).readAsStringSync().trim();
    expect(phase, isIn(['restore', 'interrupt', 'reopen']));
    final report = File(p.join(root, '$phase.json'));
    expect(report.existsSync(), isFalse);
    final session = await LexiconRuntimeSession.open(root);
    try {
      final evidence = switch (phase) {
        'restore' => await _restore(root, session),
        'interrupt' => await _prepareInterruptedReview(root, session),
        _ => _reopen(root, session),
      };
      final staged = File('${report.path}.tmp');
      staged.writeAsStringSync(
        jsonEncode({'phase': phase, 'pid': pid, ...evidence}),
        flush: true,
      );
      staged.renameSync(report.path);
      if (phase == 'interrupt') await Completer<void>().future;
    } finally {
      await session.close();
    }
  });
}

Future<Map<String, Object?>> _restore(
  String root,
  LexiconRuntimeSession session,
) async {
  final store = session.database.readingLibrary;
  final reading = _passage();
  store.save(
    reading,
    progress: ReadingProgress(
      status: ReadingStatus.reading,
      paragraph: 1,
      unfamiliar: {0},
    ),
  );
  final output = await Directory(p.join(root, 'output')).create();
  final backup = await session.catalog.backupApplication(output.path);
  store.delete(reading.id, expectedDigest: reading.digest);
  final draft = ReadingDraft(targets: const [_target], topic: 'Local note');
  final version = store.saveDraft(draft.encode());
  final runtime = session.runtimeSelection;
  final abandoned = await runtime.prepare(backup.directory);
  expect(abandoned.readings, 1);
  await runtime.discardPreview(abandoned);
  expect(Directory(abandoned.directory).existsSync(), isFalse);
  await expectLater(
    runtime.confirm(abandoned, const Uuid().v4()),
    throwsA(isA<FileSystemException>()),
  );
  expect(runtime.current.generation, 1);
  expect(store.list(), isEmpty);
  expect(store.loadDraft(id: version.id)!.payload, draft.encode());

  final accepted = await runtime.prepare(backup.directory);
  final request = const Uuid().v4();
  expect(await runtime.confirm(accepted, request), 2);
  await runtime.discardPreview(accepted);
  expect(await runtime.confirm(accepted, request), 2);
  return {
    'generation': runtime.current.generation,
    'relativeDatabase': p.relative(runtime.current.databasePath, from: root),
    'draftId': version.id,
    'draftPayload': draft.encode(),
    'materialDigest': reading.digest,
    'backup': p.relative(backup.directory, from: root),
  };
}

Future<Map<String, Object?>> _prepareInterruptedReview(
  String root,
  LexiconRuntimeSession session,
) async {
  final before = _reopen(root, session);
  final restore =
      jsonDecode(File(p.join(root, 'restore.json')).readAsStringSync()) as Map;
  final review = await session.runtimeSelection.prepare(
    p.join(root, restore['backup'] as String),
    sessionBound: true,
  );
  expect(review.readings, 1);
  expect(Directory(review.directory).existsSync(), isTrue);
  final name = p.basename(review.directory);
  final lock = p.join(
    session.runtimeSelection.restoreRoot,
    '.review-${name.substring(2)}.lock',
  );
  expect(File(lock).existsSync(), isTrue);
  return {
    ...before,
    'abandoned': p.relative(review.directory, from: root),
    'reviewLock': p.relative(lock, from: root),
  };
}

Map<String, Object?> _reopen(String root, LexiconRuntimeSession session) {
  final before =
      jsonDecode(File(p.join(root, 'restore.json')).readAsStringSync()) as Map;
  expect(before['pid'], isNot(pid));
  final interruption = File(p.join(root, 'interrupt.json'));
  if (interruption.existsSync()) {
    final report = jsonDecode(interruption.readAsStringSync()) as Map;
    expect(report['pid'], isNot(pid));
    expect(
      Directory(p.join(root, report['abandoned'] as String)).existsSync(),
      isFalse,
    );
    expect(
      File(p.join(root, report['reviewLock'] as String)).existsSync(),
      isFalse,
    );
  }
  expect(session.runtimeSelection.current.generation, 2);
  final store = session.database.readingLibrary;
  final saved = store.load(store.list().single.id)!;
  expect(saved.material.id, _materialId);
  expect(saved.material.digest, before['materialDigest']);
  expect(saved.title, _title);
  expect(saved.progress.paragraph, 1);
  expect(saved.progress.unfamiliar, {0});
  final draft = store.loadDraft(id: before['draftId'] as String)!;
  expect(draft.payload, before['draftPayload']);
  expect(draft.version.revision, 1);
  return {
    'generation': session.runtimeSelection.current.generation,
    'relativeDatabase': p.relative(session.database.dbPath, from: root),
    'materialDigest': saved.material.digest,
    'paragraph': saved.progress.paragraph,
    'marked': saved.progress.unfamiliar.toList(),
    'draftId': draft.version.id,
    'draftPayload': draft.payload,
  };
}

ReadingMaterial _passage() => ReadingMaterial(
  id: _materialId,
  createdAt: DateTime.utc(2026),
  source: ReadingMaterialSource.template,
  title: _title,
  language: 'en',
  genre: ReadingGenre.practical,
  targets: const [_target],
  paragraphs: [
    ReadingParagraph(const [ReadingSpan('Train to the city.')]),
    ReadingParagraph(const [ReadingSpan('platform', target: 0)]),
  ],
);

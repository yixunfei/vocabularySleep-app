import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_restore_preview_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_wal_history_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_runtime_selection_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import 'lexicon_rehearsal_application.dart';
import 'lexicon_rollback_process_fixture.dart';
import 'lexicon_rollback_process_probe.dart';

Future<void> runLegacyRehearsal(
  WidgetTester tester,
  String root, {
  int? historicalVersion,
}) async {
  final content = (await Directory(
    p.join(root, 'legacy-content'),
  ).create()).path;
  final schema = Platform.isAndroid && historicalVersion != null
      ? File(
          await checkedRollbackPath(
            root,
            p.join(root, 'schema-$historicalVersion.sql'),
          ),
        )
      : null;
  final fixture = await createRollbackProcessSource(
    root,
    historicalVersion: historicalVersion,
    historicalSchema: schema,
    beforePreparation: (source, book, ids) async {
      final selection = await LexiconRuntimeSelectionV2.open(
        root,
        initialDatabasePath: source,
        initialContentRoot: content,
        initialLegacyRehearsal: true,
      );
      final owner = await selection.acquireRehearsalRuntime();
      try {
        final location = await selection.openLocation();
        expect(location.isLegacyRehearsal, isTrue);
        expect(location.generation, 1);
        expect(location.databasePath, source);
        await runLexiconRehearsalApplication(tester, location, (
          state,
          _,
        ) async {
          await _loadFixtureWords(state, book, ids);
        });
        sealRollbackProcessDatabase(source);
      } finally {
        owner.close();
      }
    },
  );
  await _writeReport(rollbackEvidenceFile(root, 'legacy'), {
    ...fixture,
    'phase': 'legacy',
    'platform': Platform.operatingSystem,
    'pid': pid,
    'runtimeGeneration': 1,
    'selectedDatabasePath': fixture['source'],
    'legacySha256': await rollbackFileSha256(fixture['source'] as String),
  });
}

enum ForwardRehearsalStep { continuous, interrupt, recover }

Future<void> runForwardRehearsal(
  WidgetTester tester,
  String root, {
  required ForwardRehearsalStep step,
}) async {
  final fixture = await readRollbackEvidence(
    rollbackEvidenceFile(root, 'legacy'),
  );
  expect(fixture['phase'], 'legacy');
  expect(fixture['pid'], isNot(pid));
  final source = await checkedRollbackPath(root, fixture['source']);
  expect(await rollbackFileSha256(source), fixture['legacySha256']);
  final job = await checkedRollbackPath(root, fixture['job'], directory: true);
  await checkedRollbackPath(root, p.join(root, 'lexicon-runtime.sqlite'));
  final selection = await LexiconRuntimeSelectionV2.open(
    root,
    initialDatabasePath: source,
    initialContentRoot: p.join(root, 'legacy-content'),
    initialLegacyRehearsal: true,
  );
  final checkpoint = step == ForwardRehearsalStep.recover
      ? await readRollbackEvidence(
          rollbackEvidenceFile(root, 'forward-interrupt'),
        )
      : null;
  late LexiconForwardRehearsalPreviewV2 preview;
  late String request;
  if (checkpoint == null) {
    await resumeLexiconShadowAdoptionV2(job);
    preview = await selection.prepareForwardRehearsal(job);
    expect(selection.current.generation, 1);
    request = const Uuid().v4();
  } else {
    expect(checkpoint['pid'], isNot(pid));
    expect(
      checkpoint['selectedDatabasePath'],
      p.join(job, 'application.sqlite'),
    );
    expect(selection.current.generation, 2);
    preview = LexiconForwardRehearsalPreviewV2(
      directory: job,
      expectedGeneration: 1,
      sourceSha256: checkpoint['legacySha256'] as String,
      databaseSha256: checkpoint['pristineCanonicalSha256'] as String,
      manifestSha256: checkpoint['manifestSha256'] as String,
    );
    request = checkpoint['requestId'] as String;
  }
  expect(preview.sourceSha256, fixture['legacySha256']);
  expect(await selection.confirmForwardRehearsal(preview, request), 2);
  final owner = await selection.acquireRehearsalRuntime();
  final book = fixture['book'] as int;
  final ids = (fixture['ids'] as List).cast<int>();
  final timelineDirectory = p.join(root, 'w');
  late String snapshot, receiptSha256;
  late int answered, written, payloadBytes;
  const budget = LexiconApplicationWalBudgetV2(
    archiveBytesLimit: 4 * 1024 * 1024,
    rotateAtWalBytes: 256 * 1024,
  );
  LexiconApplicationWalTimelineV2? history;
  try {
    final location = await selection.openLocation();
    expect(location.generation, 2);
    expect(location.isLegacyRehearsal || location.isRollbackRehearsal, isFalse);
    expect(location.databasePath, p.join(job, 'application.sqlite'));
    if (checkpoint == null) {
      await Directory(timelineDirectory).create();
    } else {
      await checkedRollbackPath(root, timelineDirectory, directory: true);
    }
    final controller = await LexiconApplicationWalTimelineV2.open(
      rehearsalRoot: root,
      databasePath: location.databasePath,
      timelineDirectory: timelineDirectory,
      budget: budget,
    );
    history = controller;
    if (checkpoint == null) {
      expect(await controller.rotateIfNeeded(epoch: 1), isNull);
      (snapshot, receiptSha256) = await _commitForwardAnswer(
        tester,
        location,
        book,
        ids,
        afterAnswer: step == ForwardRehearsalStep.interrupt
            ? (snapshot, receipt) => _awaitInterruption(
                root,
                location.databasePath,
                request,
                preview,
                snapshot,
                receipt,
                budget.rotateAtWalBytes,
              )
            : null,
      );
      answered =
          await controller.rotateIfNeeded(epoch: 1) ??
          (throw StateError(
            'Answer batch did not reach the WAL rotation threshold',
          ));
    } else {
      expect(controller.activeEpoch, 2);
      snapshot = checkpoint['historicalSnapshot'] as String;
      receiptSha256 = checkpoint['historicalReceiptSha256'] as String;
      answered = await controller.rotate(epoch: 1);
    }
    expect(controller.activeEpoch, 2);
    await runLexiconRehearsalApplication(tester, location, (state, _) async {
      await _loadFixtureWords(state, book, ids);
      final paused = await state.readPinnedPracticeRecovery(
        historicalSessionId,
      );
      expect(paused.contentSnapshot.id, snapshot);
      expect(await _pausedReceiptSha256(state), receiptSha256);
      final draft = await state.loadLexiconEditDraft(state.words.last);
      await state.saveLexiconEditDraft(draft, [
        LexiconOverlayOp.set(['lemma'], liveSecondWord),
      ], eventId: 'rollback-process-after-pin');
    });
    written = await controller.seal(epoch: 2);
    payloadBytes = await controller.archivePayloadBytes();
    expect(payloadBytes, lessThanOrEqualTo(budget.archiveBytesLimit));
  } finally {
    try {
      history?.close();
    } finally {
      owner.close();
    }
  }
  expect(await selection.confirmForwardRehearsal(preview, request), 2);
  final walProof = await _replayForwardWrites(
    root,
    timelineDirectory,
    answered,
    written,
    receiptSha256,
    ids.last,
  );
  final rollback = await buildRollbackProcessFixture(
    root,
    fixture,
    historicalSnapshot: snapshot,
    historicalReceiptSha256: receiptSha256,
  );
  expect(rollback['legacySha256'], preview.sourceSha256);
  expect(rollback['canonicalSha256'], isNot(preview.databaseSha256));
  await _writeReport(rollbackEvidenceFile(root, 'fixture'), {
    ...rollback,
    'canonicalGeneration': 2,
  });
  await _writeReport(rollbackEvidenceFile(root, 'forward'), {
    'phase': 'forward',
    'platform': Platform.operatingSystem,
    'pid': pid,
    'runtimeGeneration': 2,
    'requestId': request,
    'legacySha256': preview.sourceSha256,
    'pristineCanonicalSha256': preview.databaseSha256,
    'manifestSha256': preview.manifestSha256,
    'selectedDatabasePath': rollback['canonical'],
    'writtenCanonicalSha256': rollback['canonicalSha256'],
    'historicalSnapshot': snapshot,
    'historicalReceiptSha256': receiptSha256,
    if (checkpoint != null) 'recoveredAfterPid': checkpoint['pid'],
    'walHistory': {
      ...walProof,
      'rotationThresholdBytes': budget.rotateAtWalBytes,
      'archiveBytesLimit': budget.archiveBytesLimit,
      'archivePayloadBytes': payloadBytes,
    },
  });
}

Future<(String, String)> _commitForwardAnswer(
  WidgetTester tester,
  LexiconRuntimeLocationV2 location,
  int book,
  List<int> ids, {
  Future<void> Function(String snapshot, String receipt)? afterAnswer,
}) async {
  late String snapshot, receipt;
  await runLexiconRehearsalApplication(tester, location, (state, _) async {
    await _loadFixtureWords(state, book, ids);
    final pin = await state.capturePinnedPracticeContent(
      wordbookId: book,
      orderedIds: ids,
    );
    snapshot = pin.id;
    await state.launchPinnedPracticeSession(
      context: PracticeRecoveryContext.pinned(
        sessionId: historicalSessionId,
        title: 'Historical rollback practice',
        contentSnapshot: pin,
      ),
      view: rollbackView,
    );
    await answerRollbackProcessQuestion(
      state,
      historicalSessionId,
      0,
      word: 'personal-0',
      pause: true,
    );
    receipt = await _pausedReceiptSha256(state);
    await afterAnswer?.call(snapshot, receipt);
  });
  return (snapshot, receipt);
}

Future<void> _awaitInterruption(
  String root,
  String database,
  String request,
  LexiconForwardRehearsalPreviewV2 preview,
  String snapshot,
  String receipt,
  int threshold,
) async {
  final wal = File('$database-wal');
  final bytes = await wal.length();
  expect(bytes, greaterThanOrEqualTo(threshold));
  final marker = rollbackEvidenceFile(root, 'forward-interrupt');
  final pending = File('${marker.path}.pending');
  await _writeReport(pending, {
    'phase': 'forward-interrupt',
    'platform': Platform.operatingSystem,
    'pid': pid,
    'runtimeGeneration': 2,
    'requestId': request,
    'legacySha256': preview.sourceSha256,
    'pristineCanonicalSha256': preview.databaseSha256,
    'manifestSha256': preview.manifestSha256,
    'selectedDatabasePath': database,
    'historicalSnapshot': snapshot,
    'historicalReceiptSha256': receipt,
    'walBytes': bytes,
    'walSha256': (await sha256.bind(wal.openRead(0, bytes)).first).toString(),
  });
  await pending.rename(marker.path);
  await Completer<void>().future.timeout(
    const Duration(minutes: 2),
    onTimeout: () =>
        throw StateError('The Android process was not interrupted'),
  );
}

Future<String> _pausedReceiptSha256(AppState state) async {
  final paused = await state.readPinnedPracticeRecovery(historicalSessionId);
  expect(paused.status, 'paused');
  final first = (await state.readPinnedPracticeAnswers(paused)).single;
  return sha256.convert(utf8.encode(first.payload)).toString();
}

Future<Map<String, Object?>> _replayForwardWrites(
  String root,
  String timelineDirectory,
  int answered,
  int written,
  String receiptSha256,
  int editedWordId,
) async {
  expect(answered, greaterThan(0));
  expect(written, greaterThan(answered));
  final output = await Directory(p.join(root, 'wr')).create();
  final states = <Map<String, Object?>>[];
  for (final phase in [
    (answered, 1, historicalSecondWord),
    (written, 2, liveSecondWord),
  ]) {
    final restored = await replayLexiconApplicationWalTimelineV2(
      rehearsalRoot: root,
      timelineDirectory: timelineDirectory,
      commit: phase.$1,
      outputRoot: output.path,
    );
    final db = sqlite3.open(
      p.join(restored, 'application.sqlite'),
      mode: OpenMode.readOnly,
    );
    try {
      final receipt =
          db.select(
                'SELECT payload FROM practice_answer_receipts WHERE session_id=? AND question_index=0',
                [historicalSessionId],
              ).single['payload']
              as String;
      expect(sha256.convert(utf8.encode(receipt)).toString(), receiptSha256);
      final word = db.select('SELECT word FROM words WHERE id=?', [
        editedWordId,
      ]).single['word'];
      expect(word, phase.$3);
      final replay = await readRollbackEvidence(
        File(p.join(restored, 'replay.json')),
      );
      expect(replay['timeline'], {'epoch': phase.$2, 'commit': phase.$1});
      states.add({
        'epoch': phase.$2,
        'commit': phase.$1,
        'fingerprint': replay['fingerprint'],
        'restored': restored,
        'word': word,
      });
    } finally {
      db.dispose();
    }
  }
  return {
    'timeline': timelineDirectory,
    'answerCommit': answered,
    'finalCommit': written,
    'replayedStates': states,
    'historicalReceiptSha256': receiptSha256,
  };
}

Future<void> _loadFixtureWords(
  AppState state,
  int bookId,
  List<int> ids,
) async {
  final book = state.wordbooks.singleWhere((book) => book.id == bookId);
  await state.selectWordbook(book);
  await state.loadSelectedWordbook();
  expect(state.words.map((word) => word.id), ids);
  expect(state.words.map((word) => word.word), [
    'personal-0',
    historicalSecondWord,
  ]);
}

Future<void> _writeReport(File file, Map<String, Object?> report) async {
  await file.create(exclusive: true);
  await file.writeAsString(jsonEncode(report), flush: true);
}

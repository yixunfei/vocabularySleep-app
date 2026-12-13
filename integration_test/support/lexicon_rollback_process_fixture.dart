import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_writer.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_rollback_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import '../../test/support/lexicon_shadow_process_fixture.dart';

const historicalSessionId = 'rollback-process-historical';
const freshSessionId = 'rollback-process-fresh';
const liveSecondWord = 'current-after-capture';
const historicalSecondWord = 'personal-1';
final rollbackView = const PracticeSessionPreferences().toJsonMap();

String _label(String key) => key;

Future<String> rollbackFileSha256(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

void sealRollbackProcessDatabase(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readWrite);
  try {
    if (db.select('PRAGMA journal_mode=DELETE').single['journal_mode'] !=
        'delete') {
      throw StateError('Fixture checkpoint was not sealed');
    }
  } finally {
    db.dispose();
  }
}

Future<Map<String, Object?>> createRollbackProcessSource(
  String root, {
  int? historicalVersion,
  File? historicalSchema,
  Future<void> Function(String path, int book, List<int> ids)?
  beforePreparation,
}) async {
  final fixtureDirectory = Directory(p.join(root, 'fixture'));
  if (await FileSystemEntity.type(fixtureDirectory.path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw StateError('Preparation requires a new fixture directory');
  }
  await fixtureDirectory.create();
  return createShadowProcessFixture(
    fixtureDirectory.path,
    historicalVersion: historicalVersion,
    historicalSchema: historicalSchema,
    beforePreparation: beforePreparation,
  );
}

Future<Map<String, Object?>> prepareRollbackProcessFixture(
  String root, {
  int? historicalVersion,
}) async {
  final source = await createRollbackProcessSource(
    root,
    historicalVersion: historicalVersion,
  );
  await resumeLexiconShadowAdoptionV2(source['job'] as String);
  return prepareAdoptedRollbackProcessFixture(root, source);
}

Future<Map<String, Object?>> prepareAdoptedRollbackProcessFixture(
  String root,
  Map<String, Object?> source,
) async {
  final job = source['job'] as String;
  final legacy = source['source'] as String;
  final canonical = p.join(job, 'application.sqlite');
  final book = source['book'] as int;
  final ids = (source['ids'] as List).cast<int>();
  final database = await AppDatabaseService.openIsolated(canonical);
  late String snapshotId, originalPayload;
  try {
    final catalog = await LexiconApplicationCatalogV2.open(
      database,
      p.join(job, 'content'),
    );
    try {
      final pin = await catalog.capturePracticeContent(
        wordbookId: book,
        orderedIds: ids,
      );
      snapshotId = pin.id;
      final words = await catalog.readPracticeContent(
        pin.id,
        fieldLabel: _label,
      );
      final writer = await PracticeSessionWriter.open(
        path: canonical,
        backupPath: legacy,
      );
      try {
        await writer.launchPinnedPractice(
          PracticeRecoveryContext.pinned(
            sessionId: historicalSessionId,
            title: 'Historical rollback practice',
            contentSnapshot: pin,
          ),
          rollbackView,
        );
        final answer = PracticeSessionSubmission(
          question: const PracticeQuestionIdentity(
            sessionId: historicalSessionId,
            index: 0,
          ),
          entry: words.first.word,
          remembered: true,
          createdAt: DateTime.now(),
          recoveryView: rollbackView,
          contentSnapshotId: pin.id,
        );
        originalPayload = answer.payload;
        await writer.submit(answer);
        await writer.setRecoveryStatus(historicalSessionId, 'paused');
      } finally {
        await writer.close();
      }
      final summary = database.getWordsLiteByIds(book, [ids.last]).single;
      final draft = await catalog.loadEditDraft(summary);
      await catalog.saveOverlay(
        summary: summary,
        expectedContentRevision: draft.upstream.revision,
        expectedOverlayVersion: draft.overlayVersion,
        operations: [
          LexiconOverlayOp.set(['lemma'], liveSecondWord),
        ],
        eventId: 'rollback-process-after-pin',
      );
    } finally {
      await catalog.close();
    }
  } finally {
    database.dispose();
  }
  return buildRollbackProcessFixture(
    root,
    source,
    historicalSnapshot: snapshotId,
    historicalReceiptSha256: sha256
        .convert(utf8.encode(originalPayload))
        .toString(),
  );
}

Future<Map<String, Object?>> buildRollbackProcessFixture(
  String root,
  Map<String, Object?> source, {
  required String historicalSnapshot,
  required String historicalReceiptSha256,
}) async {
  final legacy = source['source'] as String;
  final canonical = p.join(source['job'] as String, 'application.sqlite');
  sealRollbackProcessDatabase(legacy);
  sealRollbackProcessDatabase(canonical);
  final legacySha256 = await rollbackFileSha256(legacy);
  final canonicalSha256 = await rollbackFileSha256(canonical);
  final candidate = await createLexiconLegacyRollbackV2(
    legacyCheckpointPath: legacy,
    currentCheckpointPath: canonical,
    outputRoot: p.join(root, 'fixture'),
    fieldLabel: _label,
  );
  await verifyLexiconLegacyRollbackV2(candidate.directory);
  return {
    'format': 'lexicon.rollback-native-fixture.v1',
    'bookId': source['book'],
    'wordIds': source['ids'],
    'historicalSnapshot': historicalSnapshot,
    'historicalReceiptSha256': historicalReceiptSha256,
    'candidate': candidate.directory,
    'legacy': legacy,
    'canonical': canonical,
    'legacySha256': legacySha256,
    'canonicalSha256': canonicalSha256,
    'historical': ?source['historical'],
    'frozenSha256': await rollbackFileSha256(
      p.join(candidate.directory, 'practice.sqlite'),
    ),
  };
}

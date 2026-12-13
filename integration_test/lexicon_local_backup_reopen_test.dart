import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_backup_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';

import 'support/practice_process_sandbox.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'closed native 32-book backup, restore and reopen',
    (tester) async {
      if (!Platform.isAndroid || !kProfileMode) {
        throw StateError('The backup probe requires Android Profile');
      }
      final sandbox = PracticeProcessSandbox.open();
      final root = sandbox.root.path;
      final phase = (await File(
        p.join(root, 'phase.txt'),
      ).readAsString()).trim();
      final manifest = File(p.join(root, 'backup-proof.json'));
      switch (phase) {
        case 'backup':
          expect(await manifest.exists(), isFalse);
          final result = await _createAndRestore(sandbox);
          await manifest.writeAsString(jsonEncode(result), flush: true);
        case 'reopen':
          final result = await _reopen(sandbox, manifest);
          await File(
            p.join(root, 'reopen-proof.json'),
          ).writeAsString(jsonEncode(result), flush: true);
        default:
          throw StateError('Unexpected backup probe phase');
      }
    },
    timeout: const Timeout(Duration(minutes: 16)),
  );
}

Future<Map<String, Object?>> _createAndRestore(
  PracticeProcessSandbox sandbox,
) async {
  final output = await Directory(
    p.join(sandbox.root.path, 'artifacts'),
  ).create();
  final timer = Stopwatch()..start();
  var snapshotMicros = 0;
  final backup = await createLexiconApplicationBackupInWorkerV2(
    databasePath: sandbox.databasePath,
    contentRoot: p.join(sandbox.root.path, 'content'),
    outputRoot: output.path,
    onSnapshot: () async => snapshotMicros = timer.elapsedMicroseconds,
  );
  final createMicros = timer.elapsedMicroseconds;
  expect(backup.packageCount, 32);
  expect(snapshotMicros, inInclusiveRange(1, createMicros));
  timer.reset();
  final verified = await verifyLexiconApplicationBackupV2(backup.directory);
  final verifyMicros = timer.elapsedMicroseconds;
  expect(verified.databaseSha256, backup.databaseSha256);
  timer.reset();
  final restored = await restoreLexiconApplicationBackupV2(
    backupDirectory: backup.directory,
    outputRoot: output.path,
  );
  return {
    'buildMode': 'profile',
    'platform': Platform.operatingSystem,
    'pid': pid,
    'bookCount': backup.packageCount,
    'snapshotMicros': snapshotMicros,
    'createMicros': createMicros,
    'verifyMicros': verifyMicros,
    'restoreMicros': timer.elapsedMicroseconds,
    'databaseSha256': backup.databaseSha256,
    'backupDirectory': p.relative(backup.directory, from: sandbox.root.path),
    'restoredDirectory': p.relative(
      restored.directory,
      from: sandbox.root.path,
    ),
  };
}

Future<Map<String, Object?>> _reopen(
  PracticeProcessSandbox sandbox,
  File previous,
) async {
  final report = jsonDecode(await previous.readAsString()) as Map;
  expect(report['buildMode'], 'profile');
  expect(report['pid'], isNot(pid));
  final root = sandbox.root.path;
  final restored = await Directory(
    p.join(root, report['restoredDirectory'] as String),
  ).resolveSymbolicLinks();
  if (!p.isWithin(p.join(root, 'artifacts'), restored)) {
    throw StateError('Restore path escapes test artifacts');
  }
  // Opening the normal application can change SQLite metadata and sidecars.
  // Leave the published restore intact for independent validation.
  final reopened = p.join(root, 'reopened.sqlite');
  expect(await File(reopened).exists(), isFalse);
  await File(p.join(restored, 'application.sqlite')).copy(reopened);
  final timer = Stopwatch()..start();
  final app = await AppDatabaseService.openIsolated(reopened);
  try {
    final catalog = await LexiconApplicationCatalogV2.open(
      app,
      p.join(restored, 'content'),
      compactReferences: true,
    );
    try {
      final openMicros = timer.elapsedMicroseconds;
      final db = app.isolatedConnection;
      final books = db.select(
        'SELECT book_id,wordbook_id,package_id FROM v2_app_books '
        'ORDER BY wordbook_id',
      );
      expect(books, hasLength(32));
      expect(
        db.select('SELECT total,cursor FROM practice_sessions').single.values,
        [12000, 2],
      );
      expect(
        db
            .select('SELECT count(*) FROM practice_answer_receipts')
            .single
            .values,
        [2],
      );
      final details = <Map<String, Object?>>[];
      for (final book in books) {
        final word = app
            .getWordsLite(book['wordbook_id'] as int, limit: 1)
            .single;
        timer.reset();
        final detail = (await catalog.hydrate(word, fieldLabel: (key) => key))!;
        final firstMicros = timer.elapsedMicroseconds;
        timer.reset();
        final repeat = (await catalog.hydrate(word, fieldLabel: (key) => key))!;
        final repeatMicros = timer.elapsedMicroseconds;
        expect(detail.entryUid, word.entryUid);
        expect(detail.id, word.id);
        expect(detail.word, word.word);
        expect(repeat.toJsonMap(), detail.toJsonMap());
        details.add({
          'bookId': book['book_id'],
          'packageId': book['package_id'],
          'wordId': word.id,
          'headword': word.word,
          'studyId': word.entryUid,
          'firstDetailMicros': firstMicros,
          'repeatDetailMicros': repeatMicros,
        });
      }
      return {
        'buildMode': 'profile',
        'platform': Platform.operatingSystem,
        'pid': pid,
        'backupPid': report['pid'],
        'openMicros': openMicros,
        'details': details,
      };
    } finally {
      await catalog.close();
    }
  } finally {
    app.dispose();
  }
}

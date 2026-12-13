import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_backup_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_local_directory_v2.dart';

import 'support/lexicon_runtime_session.dart';
import 'support/practice_process_sandbox.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    '967 installed books survive native backup, restore and fresh reopen',
    (_) async {
      final sandbox = PracticeProcessSandbox.open();
      final root = sandbox.root.path;
      final requested = Platform.isAndroid
          ? (await File(
              p.join(root, '.directory-phase.txt'),
            ).readAsString()).trim()
          : practiceProcessSetting('PRACTICE_PROCESS_TEST_PHASE');
      expect(
        requested,
        isIn([
          'install',
          'backup',
          'backup-installed',
          'reopen',
          'restore-only',
          'reopen-restore-only',
        ]),
      );
      final alreadyInstalled = requested == 'backup-installed';
      final phase = alreadyInstalled ? 'backup' : requested;
      final report = File(p.join(root, 'directory-$phase.json'));
      expect(await report.exists(), isFalse);
      final fixture =
          Platform.environment['LEXICON_DIRECTORY_FIXTURE'] ??
          const String.fromEnvironment('LEXICON_DIRECTORY_FIXTURE');
      final fixtureSha =
          Platform.environment['LEXICON_DIRECTORY_FIXTURE_SHA256'] ??
          const String.fromEnvironment('LEXICON_DIRECTORY_FIXTURE_SHA256');
      expect(p.isAbsolute(fixture), isTrue);
      final directory = await LexiconLocalDirectoryV2.open(
        fixture,
        expectedSha256: fixtureSha,
      );
      final books = directory.filter(availableOnly: true);
      expect(books, hasLength(967));
      expect(books.fold(0, (count, book) => count + book.itemCount), 2218084);
      final result = switch (phase) {
        'install' => {
          'books': books.length,
          'installMicros': await _install(sandbox, directory, books),
        },
        'backup' => await _installAndBackup(
          sandbox,
          directory,
          books,
          alreadyInstalled,
          fixtureSha,
        ),
        'restore-only' => await _restorePriorBackup(root, books, fixtureSha),
        'reopen' => await _reopen(root, books, fixtureSha, 'backup'),
        'reopen-restore-only' => await _reopen(
          root,
          books,
          fixtureSha,
          'restore-only',
        ),
        _ => throw StateError('Unexpected directory phase'),
      };
      await report.writeAsString(
        jsonEncode({
          'pid': pid,
          'platform': Platform.operatingSystem,
          'buildMode': kProfileMode ? 'profile' : 'debug',
          'catalogSha256': fixtureSha,
          'phase': phase,
          ...result,
        }),
        flush: true,
      );
    },
    timeout: const Timeout(Duration(minutes: 90)),
  );
}

Future<Map<String, Object?>> _installAndBackup(
  PracticeProcessSandbox sandbox,
  LexiconLocalDirectoryV2 directory,
  List<LexiconDirectoryBookV2> books,
  bool alreadyInstalled,
  String fixtureSha,
) async {
  final root = sandbox.root.path;
  final output = await Directory(p.join(root, 'artifacts')).create();
  int? installPid;
  final int installMicros;
  if (alreadyInstalled) {
    final measured = await _checkInstalled(sandbox, books);
    final prior = File(p.join(root, 'directory-install.json'));
    if (Platform.isAndroid || await prior.exists()) {
      final installed = jsonDecode(await prior.readAsString()) as Map;
      expect(installed['phase'], 'install');
      expect(installed['platform'], Platform.operatingSystem);
      expect(installed['catalogSha256'], fixtureSha);
      expect(installed['books'], books.length);
      installPid = installed['pid'] as int;
      expect(installPid, isNot(pid));
      installMicros = installed['installMicros'] as int;
      expect(installMicros, greaterThanOrEqualTo(measured));
    } else {
      installMicros = measured;
    }
  } else {
    installMicros = await _install(sandbox, directory, books);
  }
  final watch = Stopwatch()..start();
  final backup = await createLexiconApplicationBackupV2(
    databasePath: sandbox.databasePath,
    contentRoot: p.join(root, 'content'),
    outputRoot: output.path,
  );
  final backupMicros = watch.elapsedMicroseconds;
  expect(backup.packageCount, books.length);
  debugPrint('Created backup containing ${backup.packageCount} packages');
  watch.reset();
  final checked = await verifyLexiconApplicationBackupV2(backup.directory);
  final verifyMicros = watch.elapsedMicroseconds;
  expect(checked.databaseSha256, backup.databaseSha256);
  expect(checked.packageCount, books.length);
  debugPrint('Verified every package in the full backup');
  watch.reset();
  final restored = await restoreLexiconApplicationBackupV2(
    backupDirectory: backup.directory,
    outputRoot: output.path,
  );
  return {
    'books': books.length,
    'reusedInstalledLibrary': alreadyInstalled,
    'installPid': ?installPid,
    'installMicros': installMicros,
    'backupMicros': backupMicros,
    'verifyMicros': verifyMicros,
    'restoreMicros': watch.elapsedMicroseconds,
    'backupDatabaseSha256': backup.databaseSha256,
    'backupDirectory': p.relative(backup.directory, from: root),
    'restoredDirectory': p.relative(restored.directory, from: root),
  };
}

Future<int> _install(
  PracticeProcessSandbox sandbox,
  LexiconLocalDirectoryV2 directory,
  List<LexiconDirectoryBookV2> books,
) async {
  expect(await File(sandbox.databasePath).exists(), isFalse);
  final root = sandbox.root.path;
  final watch = Stopwatch()..start();
  final runtime = await LexiconRuntimeSession.open(
    root,
    compactReferences: true,
  );
  final installs = File(p.join(root, 'installs.jsonl')).openWrite();
  try {
    final repository = LexiconWordbookRepositoryV2(
      runtime.catalog,
      offlineDirectory: directory,
      presentation: () => LexiconPresentationV2(
        revision: 'directory-backup',
        fieldLabel: (key) => key,
      ),
    );
    for (var i = 0; i < books.length; i++) {
      final book = books[i];
      final start = watch.elapsedMicroseconds;
      await repository.installDirectoryBook(book.id);
      installs.writeln(
        jsonEncode({
          'bookId': book.id,
          'packageId': book.packageId,
          'micros': watch.elapsedMicroseconds - start,
        }),
      );
      if ((i + 1) % 25 == 0) {
        await installs.flush();
        debugPrint('Installed ${i + 1}/${books.length} directory packages');
      }
    }
    expect(
      runtime.catalog.installedBookIds(),
      books.map((book) => book.id).toSet(),
    );
    return watch.elapsedMicroseconds;
  } finally {
    await installs.close();
    await runtime.close();
  }
}

Future<int> _checkInstalled(
  PracticeProcessSandbox sandbox,
  List<LexiconDirectoryBookV2> books,
) async {
  final recorded = await File(
    p.join(sandbox.root.path, 'installs.jsonl'),
  ).readAsLines();
  expect(recorded.length, books.length);
  final db = sqlite3.open(sandbox.databasePath, mode: OpenMode.readOnly);
  try {
    final versions = {
      for (final row in db.select('''
        SELECT b.book_id,b.package_id,w.word_count FROM v2_app_books b
        JOIN wordbooks w ON w.id=b.wordbook_id
      '''))
        row['book_id']: (row['package_id'], row['word_count']),
    };
    expect(versions.length, books.length);
    var sum = 0;
    for (var i = 0; i < books.length; i++) {
      final row = jsonDecode(recorded[i]) as Map;
      final book = books[i];
      expect(row['bookId'], book.id);
      expect(row['packageId'], book.packageId);
      expect(versions[book.id], (book.packageId, book.itemCount));
      sum += row['micros'] as int;
    }
    return sum;
  } finally {
    db.dispose();
  }
}

Future<Map<String, Object?>> _restorePriorBackup(
  String root,
  List<LexiconDirectoryBookV2> books,
  String fixtureSha,
) async {
  final sourceReport =
      Platform.environment['LEXICON_DIRECTORY_BACKUP_REPORT'] ??
      const String.fromEnvironment('LEXICON_DIRECTORY_BACKUP_REPORT');
  expect(p.isAbsolute(sourceReport), isTrue);
  final reportFile = File(await File(sourceReport).resolveSymbolicLinks());
  final prior = jsonDecode(await reportFile.readAsString()) as Map;
  expect(prior['phase'], 'backup');
  expect(prior['platform'], Platform.operatingSystem);
  expect(prior['catalogSha256'], fixtureSha);
  expect(prior['books'], books.length);
  final source = await Directory(
    p.join(reportFile.parent.path, prior['backupDirectory'] as String),
  ).resolveSymbolicLinks();
  expect(
    p.isWithin(p.join(reportFile.parent.path, 'artifacts'), source),
    isTrue,
  );
  expect(p.isWithin(root, source), isFalse);
  final output = await Directory(p.join(root, 'artifacts')).create();
  final watch = Stopwatch()..start();
  final restored = await restoreLexiconApplicationBackupV2(
    backupDirectory: source,
    outputRoot: output.path,
  );
  final restoreMicros = watch.elapsedMicroseconds;
  final receipt =
      jsonDecode(
            await File(
              p.join(restored.directory, 'restored_from.json'),
            ).readAsString(),
          )
          as Map;
  expect(receipt['source_database_sha256'], prior['backupDatabaseSha256']);
  expect(receipt['packages'], hasLength(books.length));
  return {
    'books': books.length,
    'restoreMicros': restoreMicros,
    'backupDatabaseSha256': prior['backupDatabaseSha256'],
    'restoredDatabaseSha256': receipt['restored_database_sha256'],
    'restoredDirectory': p.relative(restored.directory, from: root),
  };
}

Future<Map<String, Object?>> _reopen(
  String root,
  List<LexiconDirectoryBookV2> books,
  String fixtureSha,
  String priorPhase,
) async {
  final prior =
      jsonDecode(
            await File(
              p.join(root, 'directory-$priorPhase.json'),
            ).readAsString(),
          )
          as Map;
  expect(prior['phase'], priorPhase);
  expect(prior['catalogSha256'], fixtureSha);
  expect(prior['pid'], isNot(pid));
  final restored = await Directory(
    p.join(root, prior['restoredDirectory'] as String),
  ).resolveSymbolicLinks();
  if (!p.isWithin(p.join(root, 'artifacts'), restored)) {
    throw StateError('Restore path escapes test artifacts');
  }
  // Keep the sealed restore available for independent read-only validation.
  final copy = p.join(root, 'reopened.sqlite');
  expect(await File(copy).exists(), isFalse);
  await File(p.join(restored, 'application.sqlite')).copy(copy);
  final watch = Stopwatch()..start();
  final db = await AppDatabaseService.openIsolated(copy);
  try {
    final catalog = await LexiconApplicationCatalogV2.open(
      db,
      p.join(restored, 'content'),
      compactReferences: true,
    );
    try {
      final openMicros = watch.elapsedMicroseconds;
      final versions = catalog.installedBookVersions();
      expect(versions.length, books.length);
      final details = <Map<String, Object?>>[];
      for (final book in books) {
        final version = versions[book.id]!;
        expect(version.packageId, book.packageId);
        final summary = db.getWordsLite(version.wordbookId, limit: 1).single;
        watch.reset();
        final word = (await catalog.hydrate(
          summary,
          fieldLabel: (key) => key,
        ))!;
        final firstMicros = watch.elapsedMicroseconds;
        watch.reset();
        final repeat = await catalog.hydrate(summary, fieldLabel: (key) => key);
        final repeatMicros = watch.elapsedMicroseconds;
        expect(word.id, summary.id);
        expect(word.word, summary.word);
        expect(word.entryUid, summary.entryUid);
        expect(repeat?.toJsonMap(), word.toJsonMap());
        details.add({
          'bookId': book.id,
          'wordId': word.id,
          'studyId': word.entryUid,
          'headword': word.word,
          'firstMicros': firstMicros,
          'repeatMicros': repeatMicros,
        });
      }
      return {
        'backupPid': prior['pid'],
        'openMicros': openMicros,
        'details': details,
      };
    } finally {
      await catalog.close();
    }
  } finally {
    db.dispose();
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_local_directory_v2.dart';

import 'support/practice_process_sandbox.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'installed catalog repeatedly opens all 967 books',
    (_) async {
      final sandbox = PracticeProcessSandbox.open();
      final root = sandbox.root.path;
      final report = File(p.join(root, 'catalog-reader-churn.json'));
      final database = File(p.join(root, 'reader-churn.sqlite'));
      expect(await report.exists(), isFalse);
      expect(await database.exists(), isFalse);
      final fixture =
          Platform.environment['LEXICON_DIRECTORY_FIXTURE'] ??
          const String.fromEnvironment('LEXICON_DIRECTORY_FIXTURE');
      final fixtureSha =
          Platform.environment['LEXICON_DIRECTORY_FIXTURE_SHA256'] ??
          const String.fromEnvironment('LEXICON_DIRECTORY_FIXTURE_SHA256');
      final baseline =
          Platform.environment['LEXICON_DIRECTORY_BACKUP_REPORT'] ??
          const String.fromEnvironment('LEXICON_DIRECTORY_BACKUP_REPORT');
      expect(p.isAbsolute(fixture), isTrue);
      final directory = await LexiconLocalDirectoryV2.open(
        fixture,
        expectedSha256: fixtureSha,
      );
      final books = directory.filter(availableOnly: true);
      expect(books, hasLength(967));
      expect(books.fold(0, (count, book) => count + book.itemCount), 2218084);
      final restored = await _restoredDirectory(baseline, fixtureSha, root);
      final receipt =
          jsonDecode(
                await File(
                  p.join(restored, 'restored_from.json'),
                ).readAsString(),
              )
              as Map;
      expect(receipt['packages'], hasLength(books.length));
      final copy = await File(
        p.join(restored, 'application.sqlite'),
      ).copy(database.path);
      final databaseSha = (await sha256.bind(copy.openRead()).first).toString();
      expect(databaseSha, receipt['restored_database_sha256']);
      final beforeOpenRss = ProcessInfo.currentRss;
      final db = await AppDatabaseService.openIsolated(database.path);
      final sweeps = <Map<String, Object?>>[];
      late final int catalogOpenRss;
      late final int catalogClosedRss;
      try {
        final catalog = await LexiconApplicationCatalogV2.open(
          db,
          p.join(restored, 'content'),
          compactReferences: true,
        );
        try {
          catalogOpenRss = ProcessInfo.currentRss;
          await _sweepBooks(db, catalog, books, sweeps);
        } finally {
          await catalog.close();
        }
        catalogClosedRss = ProcessInfo.currentRss;
      } finally {
        db.dispose();
      }
      await report.writeAsString(
        jsonEncode({
          'pid': pid,
          'platform': Platform.operatingSystem,
          'buildMode': kProfileMode ? 'profile' : 'debug',
          'catalogSha256': fixtureSha,
          'databaseSha256': databaseSha,
          'beforeOpenRss': beforeOpenRss,
          'catalogOpenRss': catalogOpenRss,
          'catalogClosedRss': catalogClosedRss,
          'databaseClosedRss': ProcessInfo.currentRss,
          'processPeakRss': ProcessInfo.maxRss,
          'sweeps': sweeps,
        }),
        flush: true,
      );
    },
    timeout: const Timeout(Duration(minutes: 20)),
  );
}

Future<String> _restoredDirectory(
  String baseline,
  String fixtureSha,
  String root,
) async {
  expect(p.isAbsolute(baseline), isTrue);
  final baselineFile = File(await File(baseline).resolveSymbolicLinks());
  final prior = jsonDecode(await baselineFile.readAsString()) as Map;
  expect(prior['phase'], 'backup');
  expect(prior['platform'], Platform.operatingSystem);
  expect(prior['catalogSha256'], fixtureSha);
  final restored = await Directory(
    p.join(baselineFile.parent.path, prior['restoredDirectory'] as String),
  ).resolveSymbolicLinks();
  expect(
    p.isWithin(p.join(baselineFile.parent.path, 'artifacts'), restored),
    isTrue,
  );
  expect(p.isWithin(root, restored), isFalse);
  return restored;
}

Future<void> _sweepBooks(
  AppDatabaseService db,
  LexiconApplicationCatalogV2 catalog,
  List<LexiconDirectoryBookV2> books,
  List<Map<String, Object?>> sweeps,
) async {
  final versions = catalog.installedBookVersions();
  expect(versions.length, books.length);
  final fingerprints = <String, String>{};
  for (var sweep = 1; sweep <= 3; sweep++) {
    final beforeRss = ProcessInfo.currentRss;
    final samples = <Map<String, Object?>>[];
    for (final book in books) {
      final version = versions[book.id]!;
      expect(version.packageId, book.packageId);
      final summary = db.getWordsLite(version.wordbookId, limit: 1).single;
      final watch = Stopwatch()..start();
      final first = (await catalog.hydrate(summary, fieldLabel: (key) => key))!;
      final firstMicros = watch.elapsedMicroseconds;
      final firstRss = ProcessInfo.currentRss;
      watch.reset();
      final repeat = (await catalog.hydrate(
        summary,
        fieldLabel: (key) => key,
      ))!;
      final repeatMicros = watch.elapsedMicroseconds;
      final repeatRss = ProcessInfo.currentRss;
      expect(
        (first.id, first.word, first.entryUid),
        (summary.id, summary.word, summary.entryUid),
      );
      expect(repeat.toJsonMap(), first.toJsonMap());
      final fingerprint = sha256
          .convert(utf8.encode(jsonEncode(first.toJsonMap())))
          .toString();
      expect(fingerprint, fingerprints.putIfAbsent(book.id, () => fingerprint));
      samples.add({
        'bookId': book.id,
        'packageId': version.packageId,
        'wordId': first.id,
        'headword': first.word,
        'studyId': first.entryUid,
        'detailSha256': fingerprint,
        'firstMicros': firstMicros,
        'repeatMicros': repeatMicros,
        'firstRss': firstRss,
        'repeatRss': repeatRss,
      });
    }
    sweeps.add({
      'sweep': sweep,
      'beforeRss': beforeRss,
      'afterRss': ProcessInfo.currentRss,
      'samples': samples,
    });
    debugPrint('Finished catalog sweep $sweep (${books.length} books)');
  }
}

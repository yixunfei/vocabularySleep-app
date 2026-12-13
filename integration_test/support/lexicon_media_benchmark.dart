import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_package_manifest_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';

const lexiconMediaBenchmarkTimeout = Timeout(Duration(minutes: 3));

Future<void> measureLexiconMedia({
  required String source,
  required String application,
  required String contentRoot,
  required File output,
}) async {
  final manifest = await LexiconPackageManifestV2.read(source);
  final setupDatabase = await AppDatabaseService.createIsolated(application);
  late int bookId;
  late String snapshotId;
  final installTime = Stopwatch();
  try {
    final catalog = await LexiconApplicationCatalogV2.open(
      setupDatabase,
      contentRoot,
    );
    try {
      installTime.start();
      bookId = await catalog.installNewBook(
        source,
        name: 'Large media fixture',
        glossLanguage: 'zh',
        expectedPackageId: manifest.packageId,
      );
      installTime.stop();
      final attached = setupDatabase
          .getWordsLite(bookId)
          .singleWhere((row) => row.word == 'attached');
      snapshotId = (await catalog.capturePracticeContent(
        wordbookId: bookId,
        orderedIds: [attached.id!],
      )).id;
    } finally {
      await catalog.close();
    }
  } finally {
    setupDatabase.dispose();
  }

  final results = <Map<String, Object>>[];
  for (final entry in ['plain', 'attached', 'pinned', 'large-0']) {
    for (var repeat = 0; repeat < 7; repeat++) {
      final app = await AppDatabaseService.openIsolated(application);
      try {
        final catalog = await LexiconApplicationCatalogV2.open(
          app,
          contentRoot,
        );
        try {
          final row = app
              .getWordsLite(bookId)
              .singleWhere(
                (row) => row.word == (entry == 'pinned' ? 'attached' : entry),
              );
          final watch = Stopwatch()..start();
          final detail = entry == 'pinned'
              ? (await catalog.readPracticeContent(
                  snapshotId,
                  fieldLabel: (key) => key,
                  limit: 1,
                )).single.word
              : (await catalog.hydrate(row, fieldLabel: (key) => key))!;
          watch.stop();
          expect(detail.id, row.id);
          expect(detail.displayMeaning, '释义');
          expect(
            detail.fields.expand((field) => field.media).length,
            entry == 'plain' ? 0 : 1,
          );
          results.add({
            'entry': entry,
            'sample': repeat,
            'elapsedUs': watch.elapsedMicroseconds,
          });
        } finally {
          await catalog.close();
        }
      } finally {
        app.dispose();
      }
    }
  }
  final bytes = manifest.mediaFiles.fold<int>(
    0,
    (sum, row) => sum + (row['bytes']! as int),
  );
  await output.writeAsString(
    '${const JsonEncoder.withIndent('  ').convert({'platform': Platform.operatingSystem, 'pid': pid, 'packageId': manifest.packageId, 'mediaBytes': bytes, 'installElapsedUs': installTime.elapsedMicroseconds, 'samples': results})}\n',
    flush: true,
  );
}

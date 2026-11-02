// Opt-in disk/import-worker baseline. Not a UI, AOT or device benchmark.
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'real 50k source imports without row loss and records runtime coverage',
    () async {
      final source = File(Platform.environment['REAL_50K_SOURCE']!);
      final report =
          jsonDecode(
                await File(
                  Platform.environment['REAL_50K_REPORT']!,
                ).readAsString(),
              )
              as Map;
      expect(report['selectedCount'], 50000);
      expect(report['syntheticEntries'], 0);
      final sourceHash = (await sha256.bind(source.openRead()).first)
          .toString();
      expect(sourceHash, report['outputSha256']);
      final root = Directory(Platform.environment['REAL_50K_RUN_ROOT']!);
      expect(root.existsSync(), isTrue);
      expect(File('${root.path}/.real-50k-profile').existsSync(), isTrue);
      expect(File('${root.path}/vocabulary.db').existsSync(), isFalse);
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => root.path);
      final database = AppDatabaseService(WordbookImportService());
      try {
        await database.init();
        final rssBefore = ProcessInfo.currentRss;
        var progressCalls = 0;
        var processed = 0;
        final watch = Stopwatch()..start();
        await database.importWordbookFileAsync(
          filePath: source.absolute.path,
          name: 'Real 50k ECDICT benchmark',
          onProgress: (count, _) {
            progressCalls++;
            processed = count;
          },
        );
        final elapsed = watch.elapsedMicroseconds;
        final rssAfter = ProcessInfo.currentRss;
        final book = database.getWordbooks().singleWhere(
          (book) => book.path == source.absolute.path,
        );
        final sql = sqlite3.open(database.dbPath, mode: OpenMode.readOnly);
        late final Map<String, Object?> coverage;
        try {
          final counts = sql.select(
            'SELECT COUNT(*) n, COUNT(DISTINCT lower(trim(word))) unique_words FROM words WHERE wordbook_id = ?',
            [book.id],
          ).single;
          expect(counts['n'], 50000);
          expect(counts['unique_words'], 50000);
          expect(
            sql.select(
              'SELECT COUNT(*) n FROM words WHERE wordbook_id = ? AND (word IS NULL OR trim(word) = \'\')',
              [book.id],
            ).single['n'],
            0,
          );
          expect(
            sql.select('PRAGMA integrity_check').single.values.single,
            'ok',
          );
          final columns = sql
              .select('PRAGMA table_info(words)')
              .map((row) => row['name'] as String);
          coverage = {
            for (final column in columns)
              column: sql.select(
                'SELECT COUNT(*) n FROM words WHERE wordbook_id = ? AND "$column" IS NOT NULL AND trim(CAST("$column" AS TEXT)) NOT IN (${column.endsWith('_json') ? "'','{}','[]','null'" : "''"})',
                [book.id],
              ).single['n'],
          };
          expect(database.getWordsLite(book.id).length, 100);
        } finally {
          sql.dispose();
        }
        final dbPath = database.dbPath;
        database.dispose();
        final output = {
          'platform': Platform.operatingSystem,
          'dart': Platform.version,
          'measurement':
              'Flutter test JIT, real async file import worker, one fresh disk database',
          'source': source.absolute.path,
          'sourceSha256': sourceHash,
          'sourceBytes': source.lengthSync(),
          'rows': 50000,
          'uniqueNormalizedWords': 50000,
          'importMicros': elapsed,
          'progressCalls': progressCalls,
          'lastProgress': processed,
          'rssBeforeBytes': rssBefore,
          'rssAfterBytes': rssAfter,
          'databaseBytesAfterClose': File(dbPath).lengthSync(),
          'runtimeNonemptyFields': coverage,
          'integrity': 'ok',
          'defaultLiteWindow': 100,
          'limitations': [
            'RSS observations are not peak memory or leak proof.',
            'Single import sample; not a p95 or Android device result.',
            'Real source-derived corpus, not an audited learner curriculum; no audio URLs invented.',
          ],
        };
        File('${root.path}/import-profile.json').writeAsStringSync(
          '${const JsonEncoder.withIndent('  ').convert(output)}\n',
        );
      } finally {
        database.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      }
    },
    skip: Platform.environment['RUN_REAL_50K_IMPORT'] != '1',
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

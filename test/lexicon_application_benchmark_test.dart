import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final enabled = Platform.environment['LEXICON_LARGE_PACKAGE_TEST'] == '1';
  for (final count in [15000, 50000]) {
    test(
      'native application adoption of $count occurrences',
      () async {
        final source = Directory(
          'build/wordbook_pipeline_630_final/${count ~/ 1000}k_package',
        );
        final root = await Directory.systemTemp.createTemp(
          'lexicon-app-benchmark-',
        );
        final app = await AppDatabaseService.createIsolated(
          p.join(root.path, 'app.sqlite'),
        );
        final catalog = await LexiconApplicationCatalogV2.open(
          app,
          p.join(root.path, 'content'),
        );
        final clock = Stopwatch()..start();
        var last = 0, maxGap = 0, ticks = 0;
        final heartbeat = Timer.periodic(const Duration(milliseconds: 8), (_) {
          final now = clock.elapsedMicroseconds;
          if (now - last > maxGap) maxGap = now - last;
          last = now;
          ticks++;
        });
        try {
          final book = await catalog.installNewBook(
            source.absolute.path,
            name: 'Benchmark',
            glossLanguage: 'zh',
          );
          final installMs = clock.elapsedMilliseconds;
          heartbeat.cancel();
          if (clock.elapsedMicroseconds - last > maxGap) {
            maxGap = clock.elapsedMicroseconds - last;
          }
          final db = app.isolatedConnection;
          expect(
            db.select('SELECT COUNT(*) AS n FROM words').single['n'],
            count,
          );
          expect(
            db.select('SELECT COUNT(*) AS n FROM v2_study_items').single['n'],
            count,
          );
          expect(db.select('PRAGMA foreign_key_check'), isEmpty);
          expect(
            db.select('SELECT * FROM words WHERE entry_json IS NOT NULL'),
            isEmpty,
          );
          expect(db.select('SELECT * FROM word_fields'), isEmpty);
          clock.reset();
          final summaries = app.getWordsLite(book, limit: 60);
          final pageUs = clock.elapsedMicroseconds;
          clock.reset();
          for (final summary in summaries) {
            final full = await catalog.hydrate(
              summary,
              fieldLabel: (key) => key,
            );
            expect(full!.id, summary.id);
          }
          final first60Ms = clock.elapsedMilliseconds;
          db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
          final stats =
              db.select('PRAGMA freelist_count').single.values.single as int;
          final pageSize =
              db.select('PRAGMA page_size').single.values.single as int;
          final result = {
            'items': count,
            'package_id': db
                .select('SELECT package_id FROM v2_app_books')
                .single['package_id'],
            'application_install_ms': installMs,
            ...db
                .select('SELECT staging_ms,adoption_ms FROM v2_app_import_jobs')
                .single,
            'install_heartbeat_ticks': ticks,
            'install_heartbeat_max_gap_us': maxGap,
            'native_summary_60_us': pageUs,
            'first_hydrate_60_including_worker_open_ms': first60Ms,
            'application_db_bytes': await File(app.dbPath).length(),
            'application_reusable_free_bytes': stats * pageSize,
            'content_sqlite_bytes': await File(
              p.join(source.path, 'content.sqlite'),
            ).length(),
            'scope':
                'Windows Flutter test; full native schema and IDs, no application UI, no device frames, no legacy size baseline',
          };
          final output = Platform.environment['LEXICON_BENCHMARK_OUTPUT'];
          if (output != null) {
            await Directory(output).create(recursive: true);
            await File(p.join(output, 'application_$count.json')).writeAsString(
              '${const JsonEncoder.withIndent('  ').convert(result)}\n',
            );
          }
          // ignore: avoid_print
          print(jsonEncode(result));
        } finally {
          heartbeat.cancel();
          await catalog.close();
          app.dispose();
          await root.delete(recursive: true);
        }
      },
      skip: !enabled ? 'Opt-in real large application benchmark' : false,
      timeout: const Timeout(Duration(minutes: 10)),
    );
  }
}

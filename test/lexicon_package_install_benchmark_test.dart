import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_content_worker_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_package_installer_v2.dart';

void main() {
  final enabled = Platform.environment['LEXICON_LARGE_PACKAGE_TEST'] == '1';
  for (final count in [15000, 50000]) {
    final source = Directory(
      'build/wordbook_pipeline_630_final/${count ~/ 1000}k_package',
    );
    test(
      'isolated $count item package install and bounded reading',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'lexicon-benchmark-',
        );
        final db = sqlite3.open(p.join(root.path, 'app.sqlite'));
        db.execute('PRAGMA foreign_keys=ON');
        final baseline = ProcessInfo.currentRss;
        var peak = baseline;
        final timer = Timer.periodic(const Duration(milliseconds: 25), (_) {
          final current = ProcessInfo.currentRss;
          if (current > peak) peak = current;
        });
        try {
          final installer = await LexiconPackageInstallerV2.open(
            db,
            p.join(root.path, 'content'),
          );
          final clock = Stopwatch()..start();
          final selection = await installer.install(
            source.absolute.path,
            expectedGeneration: 0,
          );
          final installMs = clock.elapsedMilliseconds;
          clock.reset();
          final reader = await selection.open();
          final openMs = clock.elapsedMilliseconds;
          try {
            expect(reader.itemCount, count);
            clock.reset();
            final page = reader.page(limit: 60);
            final pageUs = clock.elapsedMicroseconds;
            clock.reset();
            for (final item in page) {
              expect(
                reader.detail(item.entryId, revision: item.revision),
                isNotNull,
              );
            }
            final hydrateUs = clock.elapsedMicroseconds;
            var total = 0;
            var ordinal = 0;
            while (true) {
              final items = reader.page(afterOrdinal: ordinal, limit: 200);
              if (items.isEmpty) break;
              total += items.length;
              ordinal = items.last.ordinal;
            }
            expect(total, count);
            final workerResult = await _measureWorker(selection, count);
            final result = {
              'items': count,
              'source': source.absolute.path,
              'package_id': selection.packageId,
              'install_ms': installMs,
              'open_ms': openMs,
              'first_60_summary_us': pageUs,
              'first_60_details_us': hydrateUs,
              ...workerResult,
              'rss_before_bytes': baseline,
              'rss_sampled_peak_bytes': peak,
              'rss_after_bytes': ProcessInfo.currentRss,
              'scope':
                  'Windows Flutter test process, 25ms RSS sampling; not device or full application acceptance',
            };
            final output = Platform.environment['LEXICON_BENCHMARK_OUTPUT'];
            if (output != null) {
              await Directory(output).create(recursive: true);
              await File(p.join(output, 'install_$count.json')).writeAsString(
                '${const JsonEncoder.withIndent('  ').convert(result)}\n',
              );
            }
            // ignore: avoid_print
            print(jsonEncode(result));
          } finally {
            reader.dispose();
          }
        } finally {
          timer.cancel();
          db.dispose();
          await root.delete(recursive: true);
        }
      },
      skip: !enabled ? 'Opt-in large source benchmark' : false,
      timeout: const Timeout(Duration(minutes: 10)),
    );
  }
}

Future<Map<String, Object?>> _measureWorker(
  LexiconContentSelectionV2 selection,
  int count,
) async {
  final clock = Stopwatch()..start();
  var lastTick = 0;
  var ticks = 0;
  var maxGap = 0;
  final heartbeat = Timer.periodic(const Duration(milliseconds: 8), (_) {
    final now = clock.elapsedMicroseconds;
    final gap = now - lastTick;
    if (gap > maxGap) maxGap = gap;
    lastTick = now;
    ticks++;
  });
  LexiconContentWorkerV2? worker;
  try {
    worker = await LexiconContentWorkerV2.open(selection);
    final opened = clock.elapsedMilliseconds;
    final finalGap = clock.elapsedMicroseconds - lastTick;
    if (finalGap > maxGap) maxGap = finalGap;
    heartbeat.cancel();
    expect(worker.itemCount, count);
    expect(ticks, greaterThan(0));
    clock.reset();
    final page = await worker.page(limit: 60);
    final pageUs = clock.elapsedMicroseconds;
    clock.reset();
    final entries = await worker.details([
      for (final item in page) LexiconEntryRefV2(item.entryId, item.revision),
    ]);
    expect(entries.whereType<LexiconEntryV2>(), hasLength(60));
    return {
      'worker_open_ms': opened,
      'worker_open_heartbeat_ticks': ticks,
      'worker_open_heartbeat_max_gap_us': maxGap,
      'worker_first_60_summary_us': pageUs,
      'worker_first_60_details_us': clock.elapsedMicroseconds,
    };
  } finally {
    heartbeat.cancel();
    await worker?.close();
  }
}

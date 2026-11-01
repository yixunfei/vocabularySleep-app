// PLAN_518: isolated desktop microbenchmark, not a device/frame benchmark.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/background_safety_snapshot.dart';
import 'package:vocabulary_sleep_app/src/utils/play_config_api_key_persistence.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) throw ArgumentError('Expected marked profile run root');
  final root = Directory(args.single).resolveSymbolicLinksSync();
  final base = Directory('build/practice_process_runs').absolute.path;
  if (!p.isWithin(base, root) ||
      !File(p.join(root, '.practice-process-test')).existsSync()) {
    throw StateError('Only a marked isolated profile database is allowed');
  }
  final output = Directory('build').createTempSync('backup-profile-').absolute;
  final copyPath = p.join(output.path, 'source.db');
  final original = sqlite3.open(
    p.join(root, 'support/vocabulary.db'),
    mode: OpenMode.readOnly,
  );
  try {
    original.execute("VACUUM INTO '${copyPath.replaceAll("'", "''")}'");
  } finally {
    original.dispose();
  }
  final source = sqlite3.open(copyPath);
  final samples = <Map<String, Object>>[];
  try {
    source.execute('PRAGMA journal_mode=WAL');
    final words = source.select('SELECT COUNT(*) AS n FROM words').single['n'];
    final lease = source
        .select('SELECT COUNT(*) AS n FROM practice_writer_lease')
        .single['n'];
    if (lease != 0) throw StateError('Source contains a writer lease');
    for (var round = 0; round < 12; round++) {
      for (final mode
          in round.isEven ? ['sync', 'background'] : ['background', 'sync']) {
        final clock = Stopwatch()..start();
        var last = 0;
        var maxGap = 0;
        final timer = Timer.periodic(const Duration(milliseconds: 1), (_) {
          final now = clock.elapsedMicroseconds;
          final gap = now - last;
          if (gap > maxGap) maxGap = gap;
          last = now;
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        final start = clock.elapsedMicroseconds;
        late String target;
        try {
          if (mode == 'sync') {
            target = p.join(output.path, 'sync_$round.db');
            source.execute('PRAGMA wal_checkpoint(FULL)');
            source.execute("VACUUM INTO '${target.replaceAll("'", "''")}'");
            final backup = sqlite3.open(target);
            try {
              final rows = backup.select(
                'SELECT value FROM settings WHERE key=?',
                [playConfigSettingKey],
              );
              if (rows.isNotEmpty) {
                final raw = rows.single['value'] as String?;
                final stripped = stripPlayConfigApiKeysFromRaw(raw);
                if (stripped != null && stripped != raw) {
                  backup.execute('UPDATE settings SET value=? WHERE key=?', [
                    stripped,
                    playConfigSettingKey,
                  ]);
                }
              }
            } finally {
              backup.dispose();
            }
          } else {
            target = await createBackgroundSafetySnapshot(
              sourcePath: copyPath,
              backupDirectory: output.path,
              fileStem: 'background_$round',
            );
          }
          final elapsed = clock.elapsedMicroseconds - start;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          if (round >= 2) {
            samples.add({
              'mode': mode,
              'elapsedMicros': elapsed,
              'maxCallerGapMicros': maxGap,
            });
          }
        } finally {
          timer.cancel();
        }
        final check = sqlite3.open(target, mode: OpenMode.readOnly);
        try {
          if (check.select('PRAGMA integrity_check').single.values.single !=
                  'ok' ||
              check.select('SELECT COUNT(*) AS n FROM words').single['n'] !=
                  words) {
            throw StateError('Snapshot data mismatch');
          }
        } finally {
          check.dispose();
        }
      }
    }
    final stageProbe = probeStages(source, output.path);
    final result = {
      'stageProbeMicros': stageProbe,
      'source': root,
      'isolatedCopy': copyPath,
      'wordCount': words,
      'platform': Platform.operatingSystem,
      'dart': Platform.version,
      'note':
          'Desktop Dart microbenchmark (JIT or AOT); alternating order, two warmup pairs excluded. Background includes sanitization and integrity checks; the separate stage probe measures redundant compaction only for attribution. Not Flutter frames or device evidence.',
      'samples': samples,
    };
    final report = File(p.join(output.path, 'report.json'));
    report.writeAsStringSync('${jsonEncode(result)}\n');
    stdout.writeln(report.path);
  } finally {
    source.dispose();
  }
}

// Attribution probe on the same isolated source; not included in paired samples.
Map<String, int> probeStages(Database source, String directory) {
  final times = <String, int>{};
  void measure(String label, void Function() action) {
    final watch = Stopwatch()..start();
    action();
    times[label] = watch.elapsedMicroseconds;
  }

  final target = p.join(directory, 'stage_probe.db');
  measure(
    'copy',
    () => source.execute("VACUUM INTO '${target.replaceAll("'", "''")}'"),
  );
  final backup = sqlite3.open(target);
  try {
    measure('strip', () {
      backup.execute('PRAGMA journal_mode=DELETE');
      backup.execute('PRAGMA secure_delete=ON');
      final rows = backup.select('SELECT value FROM settings WHERE key=?', [
        playConfigSettingKey,
      ]);
      if (rows.isNotEmpty) {
        final raw = rows.single['value'] as String?;
        final stripped = stripPlayConfigApiKeysFromRaw(raw);
        if (stripped != null && stripped != raw) {
          backup.execute('UPDATE settings SET value=? WHERE key=?', [
            stripped,
            playConfigSettingKey,
          ]);
        }
      }
    });
    measure('secondVacuum', () => backup.execute('VACUUM'));
    measure('integrity', () {
      if (backup.select('PRAGMA integrity_check').single.values.single !=
          'ok') {
        throw StateError('Probe integrity failure');
      }
    });
  } finally {
    backup.dispose();
  }
  return times;
}

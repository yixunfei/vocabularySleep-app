import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../utils/play_config_api_key_persistence.dart';
import 'learning/learning_performance_trace.dart';

/// Creates a verified snapshot off the caller isolate. The database service
/// coordinates restore/disposal and refuses caller transactions before entry.
Future<String> createBackgroundSafetySnapshot({
  required String sourcePath,
  required String backupDirectory,
  required String fileStem,
}) {
  if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(fileStem)) {
    throw ArgumentError.value(fileStem, 'fileStem');
  }
  return Isolate.run(
    () => _createSnapshot(sourcePath, backupDirectory, fileStem),
  );
}

String _createSnapshot(String sourcePath, String directory, String stem) {
  final parent = Directory(directory)..createSync(recursive: true);
  // A per-attempt directory prevents collisions and makes cleanup ownership
  // explicit. Only a verified and sanitized .db becomes visible in the parent.
  final staging = parent.createTempSync('.snapshot-');
  final stagedPath = p.join(staging.path, 'snapshot.db');
  try {
    final source = sqlite3.open(sourcePath, mode: OpenMode.readOnly);
    try {
      source.execute('PRAGMA busy_timeout=5000');
      LearningPerformanceTrace.sync(
        'snapshot.vacuum',
        () =>
            source.execute("VACUUM INTO '${stagedPath.replaceAll("'", "''")}'"),
      );
    } finally {
      source.dispose();
    }
    final snapshot = sqlite3.open(stagedPath);
    try {
      final leaseTable = snapshot.select(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name='practice_writer_lease'",
      );
      if (leaseTable.isNotEmpty &&
          snapshot
              .select('SELECT 1 FROM practice_writer_lease LIMIT 1')
              .isNotEmpty) {
        throw StateError('Snapshot contains an active practice writer');
      }
      snapshot.execute('PRAGMA journal_mode=DELETE');
      snapshot.execute('PRAGMA secure_delete=ON');
      final rows = snapshot.select('SELECT value FROM settings WHERE key=?', [
        playConfigSettingKey,
      ]);
      if (rows.isNotEmpty) {
        final raw = rows.single['value'] as String?;
        final stripped = stripPlayConfigApiKeysFromRaw(raw);
        if (raw != null && raw.trim().isNotEmpty && stripped == null) {
          throw StateError('Cannot safely sanitize malformed playConfig');
        }
        if (stripped != null && stripped != raw) {
          snapshot.execute('UPDATE settings SET value=? WHERE key=?', [
            stripped,
            playConfigSettingKey,
          ]);
        }
      }
      // VACUUM INTO already omitted source free pages; secure_delete erases
      // replaced credential bytes without a second full-database compaction.
      final integrity = LearningPerformanceTrace.sync(
        'snapshot.integrity',
        () => snapshot.select('PRAGMA integrity_check'),
      );
      if (integrity.length != 1 || integrity.single.values.single != 'ok') {
        throw StateError('Snapshot integrity check failed');
      }
    } finally {
      snapshot.dispose();
    }
    final target = p.join(
      parent.path,
      '${stem}_${p.basename(staging.path)}.db',
    );
    if (File(target).existsSync()) throw StateError('Snapshot target exists');
    LearningPerformanceTrace.sync(
      'snapshot.publish',
      () => File(stagedPath).renameSync(target),
    );
    return target;
  } finally {
    staging.deleteSync(recursive: true);
  }
}

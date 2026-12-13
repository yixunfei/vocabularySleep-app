part of 'lexicon_application_wal_history_v2.dart';

const _timelineFileName = 'timeline.sqlite';

Future<String> _timelineFile(String directory, {required bool create}) async {
  final file = File(p.join(directory, _timelineFileName));
  if (create &&
      await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.notFound) {
    await file.create(exclusive: true);
  }
  return requireLexiconCheckpointFileV2(file.path);
}

Future<PracticeWriterOwnership> _timelineLock(String path) async {
  final sidecar = '$path.practice-owner.sqlite';
  if (await FileSystemEntity.type(sidecar, followLinks: false) !=
      FileSystemEntityType.notFound) {
    await requireLexiconCheckpointFileV2(sidecar);
  }
  return PracticeWriterOwnership.acquire(path);
}

Row _timelineMeta(Database db) {
  final rows = db.select('SELECT * FROM wal_timeline_meta');
  if (rows.length != 1 || rows.single['version'] != 1) {
    throw StateError('Unsupported WAL timeline');
  }
  return rows.single;
}

void _initializeTimeline(Database db, String source, String fingerprint) {
  db.execute('BEGIN IMMEDIATE');
  try {
    db.execute('''
      CREATE TABLE wal_timeline_meta(
        version INTEGER NOT NULL,
        source TEXT NOT NULL,
        initial_fingerprint TEXT NOT NULL
      );
      CREATE TABLE wal_timeline_epochs(
        id INTEGER PRIMARY KEY,
        start_commit INTEGER NOT NULL CHECK(start_commit >= 0),
        baseline_fingerprint TEXT NOT NULL,
        seed TEXT NOT NULL,
        seed_sha256 TEXT NOT NULL,
        end_commit INTEGER,
        terminal_fingerprint TEXT,
        archive TEXT,
        archive_sha256 TEXT,
        CHECK(
          (end_commit IS NULL AND terminal_fingerprint IS NULL AND
            archive IS NULL AND archive_sha256 IS NULL)
          OR
          (end_commit IS NOT NULL AND end_commit >= start_commit AND
            terminal_fingerprint IS NOT NULL AND archive IS NOT NULL AND
            archive_sha256 IS NOT NULL)
        )
      );
    ''');
    db.execute('INSERT INTO wal_timeline_meta VALUES(1,?,?)', [
      source,
      fingerprint,
    ]);
    db.execute('COMMIT');
  } finally {
    if (!db.autocommit) db.execute('ROLLBACK');
  }
}

List<Row> _timelineEpochs(Database db, String initialFingerprint) {
  final epochs = db.select('SELECT * FROM wal_timeline_epochs ORDER BY id');
  int? next = 0;
  String? fingerprint = initialFingerprint;
  for (var i = 0; i < epochs.length; i++) {
    final epoch = epochs[i];
    if (next == null ||
        epoch['id'] != i + 1 ||
        epoch['start_commit'] != next ||
        epoch['baseline_fingerprint'] != fingerprint) {
      throw StateError('WAL epoch sequence is discontinuous');
    }
    next = epoch['end_commit'] as int?;
    fingerprint = epoch['terminal_fingerprint'] as String?;
  }
  return epochs;
}

Future<String> _walManifestDigest(String archive) async {
  final manifest = await requireLexiconCheckpointFileV2(
    p.join(archive, 'history.json'),
  );
  return (await lexiconCheckpointEvidenceV2(manifest))['sha256'] as String;
}

String _epochArchivePath(String directory, Object? relative) {
  if (relative is! String || p.isAbsolute(relative)) {
    throw StateError('Invalid WAL epoch archive path');
  }
  final path = p.normalize(p.join(directory, relative));
  if (!p.isWithin(directory, path)) {
    throw StateError('WAL epoch archive escapes its timeline');
  }
  return path;
}

Future<(LexiconApplicationWalArchiveV2, List<int>)> _readTimelineArchive(
  String root,
  String directory,
  Row epoch, {
  required bool sealed,
}) async {
  final pathKey = sealed ? 'archive' : 'seed';
  final digestKey = sealed ? 'archive_sha256' : 'seed_sha256';
  final address = _epochArchivePath(directory, epoch[pathKey]);
  final result = await _readWalArchive(
    root,
    address,
    manifestSha256: epoch[digestKey] as String,
  );
  final archive = result.$1;
  final start = epoch['baseline_fingerprint'];
  final end = sealed ? epoch['terminal_fingerprint'] : start;
  final commits = sealed
      ? (epoch['end_commit'] as int) - (epoch['start_commit'] as int) + 1
      : 1;
  if (archive.baselineFingerprint != start ||
      archive.terminalFingerprint != end ||
      archive.commits != commits) {
    throw StateError('WAL archive does not match its epoch record');
  }
  return result;
}

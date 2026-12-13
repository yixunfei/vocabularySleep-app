part of 'lexicon_application_wal_history_v2.dart';

/// Limits retained baselines, commit prefixes and manifests in a rehearsal.
/// The writer must offer a quiescent boundary before a WAL grows beyond the
/// capture limit. SQLite working files and restore outputs have separate costs.
class LexiconApplicationWalBudgetV2 {
  const LexiconApplicationWalBudgetV2({
    required this.archiveBytesLimit,
    required this.rotateAtWalBytes,
  });

  final int archiveBytesLimit, rotateAtWalBytes;

  void _validate() {
    if (archiveBytesLimit <= 0 ||
        rotateAtWalBytes <= 0 ||
        rotateAtWalBytes >= _walBytesLimit) {
      throw ArgumentError('Invalid WAL timeline budget or rotation threshold');
    }
  }
}

class LexiconWalArchiveCapacityExceededV2 extends StateError {
  LexiconWalArchiveCapacityExceededV2(this.used, this.requested, this.limit)
    : super(
        'WAL archive payload requires $used + $requested bytes, limit $limit',
      );

  final int used, requested, limit;
}

Future<LexiconApplicationWalBudgetV2?> _configureWalBudget(
  Database db,
  String directory,
  LexiconApplicationWalBudgetV2? requested,
) async {
  final hasBudget = db.select("""
    SELECT 1 FROM sqlite_master
    WHERE type='table' AND name='wal_timeline_budget'
  """).isNotEmpty;
  if (hasBudget) {
    final row = db.select('SELECT * FROM wal_timeline_budget').single;
    final stored = LexiconApplicationWalBudgetV2(
      archiveBytesLimit: row['archive_bytes_limit'] as int,
      rotateAtWalBytes: row['rotate_at_wal_bytes'] as int,
    ).._validate();
    if (requested == null) return stored;
    if (requested.rotateAtWalBytes != stored.rotateAtWalBytes ||
        requested.archiveBytesLimit < stored.archiveBytesLimit) {
      throw StateError(
        'WAL archive budget only accepts an increase in capacity',
      );
    }
    if (requested.archiveBytesLimit != stored.archiveBytesLimit) {
      db.execute('UPDATE wal_timeline_budget SET archive_bytes_limit=?', [
        requested.archiveBytesLimit,
      ]);
    }
    return requested;
  }
  if (requested == null) return null;
  await _requireWalArchiveCapacity(directory, requested, 0);
  db.execute('BEGIN IMMEDIATE');
  try {
    db.execute('''
      CREATE TABLE wal_timeline_budget(
        singleton INTEGER PRIMARY KEY CHECK(singleton=1),
        archive_bytes_limit INTEGER NOT NULL,
        rotate_at_wal_bytes INTEGER NOT NULL
      )
    ''');
    db.execute('INSERT INTO wal_timeline_budget VALUES (1,?,?)', [
      requested.archiveBytesLimit,
      requested.rotateAtWalBytes,
    ]);
    db.execute('COMMIT');
  } finally {
    if (!db.autocommit) db.execute('ROLLBACK');
  }
  return requested;
}

Future<void> _requireWalArchiveCapacity(
  String directory,
  LexiconApplicationWalBudgetV2 budget,
  int bytes,
) async {
  final used = await _walArchivePayloadBytes(directory);
  if (bytes > budget.archiveBytesLimit - used) {
    throw LexiconWalArchiveCapacityExceededV2(
      used,
      bytes,
      budget.archiveBytesLimit,
    );
  }
}

Future<int> _walArchivePayloadBytes(String directory) async {
  var total = 0;
  await for (final capture in Directory(directory).list(followLinks: false)) {
    if (!p.basename(capture.path).startsWith('wal-capture-')) continue;
    if (capture is! Directory) {
      throw StateError('Invalid WAL capture directory');
    }
    await for (final file in capture.list(
      recursive: true,
      followLinks: false,
    )) {
      if (file is Link) {
        throw StateError('WAL capture contains a symbolic link');
      }
      if (file is File &&
          const {
            'baseline.sqlite',
            'committed.wal',
            'history.json',
          }.contains(p.basename(file.path))) {
        total += await file.length();
      }
    }
  }
  return total;
}

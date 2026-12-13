part of 'lexicon_application_wal_history_v2.dart';

/// Durable WAL epochs for one application in a marked rehearsal. Coordinate
/// writer startup with [open] and drain application connections before
/// [rotate]. The database is never replaced with an archived copy.
class LexiconApplicationWalTimelineV2 {
  LexiconApplicationWalTimelineV2._(
    this._root,
    this._source,
    this._directory,
    this._db,
    this._lock,
    this._initial,
    this.budget,
  );

  final String _root, _source, _directory, _initial;
  final Database _db;
  final PracticeWriterOwnership _lock;
  final LexiconApplicationWalBudgetV2? budget;
  LexiconApplicationWalCaptureV2? _capture;
  bool _rotating = false, _closed = false;

  int get activeEpoch {
    if (_capture == null) throw StateError('No live WAL epoch');
    return _timelineEpochs(_db, _initial).last['id'] as int;
  }

  static Future<LexiconApplicationWalTimelineV2> open({
    required String rehearsalRoot,
    required String databasePath,
    required String timelineDirectory,
    LexiconApplicationWalBudgetV2? budget,
  }) async {
    budget?._validate();
    final root = await _walRehearsalRoot(rehearsalRoot);
    final directory = await _ownedWalDirectory(root, timelineDirectory);
    final source = await requireLexiconCheckpointFileV2(databasePath);
    if (!p.isWithin(root, source)) {
      throw StateError('WAL timeline database escapes rehearsal');
    }
    final path = await _timelineFile(directory, create: true);
    final lock = await _timelineLock(path);
    Database? db;
    try {
      db = sqlite3.open(path, mode: OpenMode.readWrite);
      db.execute('PRAGMA synchronous=FULL');
      _requireWalMode(db, 'DELETE');
      final relative = p.relative(source, from: root);
      if (db.select('SELECT 1 FROM sqlite_master LIMIT 1').isEmpty) {
        final initial = await LexiconApplicationCheckpointV2.open(source);
        try {
          await initial.verify();
          _initializeTimeline(
            db,
            relative,
            initial.audit['fingerprint'] as String,
          );
        } finally {
          initial.close();
        }
      }
      final meta = _timelineMeta(db);
      if (meta['source'] != relative) {
        throw StateError('WAL timeline belongs to another application');
      }
      final timeline = LexiconApplicationWalTimelineV2._(
        root,
        source,
        directory,
        db,
        lock,
        meta['initial_fingerprint'] as String,
        await _configureWalBudget(db, directory, budget),
      );
      await timeline._recoverAndStart();
      return timeline;
    } catch (_) {
      db?.dispose();
      lock.close();
      rethrow;
    }
  }

  Future<int> archivePayloadBytes() => _walArchivePayloadBytes(_directory);

  /// Check at a quiescent application boundary. Return null below threshold,
  /// otherwise return the same global boundary as [rotate].
  Future<int?> rotateIfNeeded({required int epoch}) async {
    if (_closed || _rotating) throw StateError('WAL timeline unavailable');
    final policy = budget;
    if (policy == null) {
      throw StateError('WAL timeline has no rotation threshold');
    }
    if (_capture != null && epoch == activeEpoch) {
      final wal = await _liveWalFile(_source);
      if ((await wal?.length() ?? 0) < policy.rotateAtWalBytes) return null;
    }
    return rotate(epoch: epoch);
  }

  Future<void> _reserveArchive(int bytes) async {
    final policy = budget;
    if (policy != null) {
      await _requireWalArchiveCapacity(_directory, policy, bytes);
    }
  }

  /// Returns the global commit boundary for an epoch. A retry for a sealed
  /// epoch returns the same boundary even after a new epoch has started.
  Future<int> rotate({
    required int epoch,
    Future<void> Function()? afterSeal,
  }) => _finish(epoch, startNext: true, afterSeal: afterSeal);

  /// Archive and seal the last live epoch so another rehearsal can use the
  /// resulting closed DELETE checkpoint.
  Future<int> seal({required int epoch}) => _finish(epoch, startNext: false);

  Future<int> _finish(
    int epoch, {
    required bool startNext,
    Future<void> Function()? afterSeal,
  }) async {
    if (_closed || _rotating) throw StateError('WAL timeline unavailable');
    _rotating = true;
    try {
      final epochs = _timelineEpochs(_db, _initial);
      if (epoch < 1 || epoch > epochs.length) {
        throw StateError('Unknown WAL epoch');
      }
      final row = epochs[epoch - 1];
      final end = row['end_commit'] as int?;
      if (end != null) {
        if (_capture == null && epoch == epochs.length) {
          await _finishHandoff(row, startNext);
        }
        return end;
      }
      final capture = _capture;
      if (capture == null) throw StateError('Missing active WAL capture');
      final boundary = await _sealEpoch(row, capture);
      _capture = null;
      try {
        await afterSeal?.call();
      } finally {
        capture.close();
      }
      await _finishHandoff(_timelineEpochs(_db, _initial).last, startNext);
      return boundary;
    } finally {
      _rotating = false;
    }
  }

  Future<void> _finishHandoff(Row epoch, bool startNext) async {
    if (startNext) {
      await _startNext();
    } else {
      final (archive, _) = await _readTimelineArchive(
        _root,
        _directory,
        epoch,
        sealed: true,
      );
      await _sealSourceAt(archive.terminalFingerprint);
    }
  }

  Future<void> _recoverAndStart() async {
    final last = _timelineEpochs(_db, _initial).lastOrNull;
    if (last != null && last['end_commit'] == null) {
      final (seed, _) = await _readTimelineArchive(
        _root,
        _directory,
        last,
        sealed: false,
      );
      final anchor = _openWalConnection(_source, keepWal: true);
      try {
        final recovery = LexiconApplicationWalCaptureV2._(
          _source,
          p.dirname(seed.directory),
          anchor,
          seed._baseline,
          seed.baselineFingerprint,
          keepWal: true,
          recovering: true,
          reserveArchive: budget == null ? null : _reserveArchive,
        ).._latest = seed;
        await _sealEpoch(last, recovery);
      } finally {
        anchor.dispose();
      }
    }
    await _startNext();
  }

  Future<int> _sealEpoch(
    Row epoch,
    LexiconApplicationWalCaptureV2 capture,
  ) async {
    final sourceOwner = await _timelineLock(_source);
    try {
      final archive = await capture.capture();
      if (archive.commits < 1 ||
          archive.baselineFingerprint != epoch['baseline_fingerprint']) {
        throw StateError('WAL epoch is missing its start commit');
      }
      final end = (epoch['start_commit'] as int) + archive.commits - 1;
      final digest = await _walManifestDigest(archive.directory);
      _db.execute(
        '''
        UPDATE wal_timeline_epochs
        SET end_commit=?,terminal_fingerprint=?,archive=?,archive_sha256=?
        WHERE id=? AND end_commit IS NULL
      ''',
        [
          end,
          archive.terminalFingerprint,
          p.relative(archive.directory, from: _directory),
          digest,
          epoch['id'],
        ],
      );
      if (_db.updatedRows != 1) throw StateError('WAL epoch already sealed');
      return end;
    } finally {
      sourceOwner.close();
    }
  }

  Future<void> _startNext() async {
    final epochs = _timelineEpochs(_db, _initial);
    final last = epochs.lastOrNull;
    final end = last == null ? 0 : last['end_commit'] as int;
    final fingerprint = last == null
        ? _initial
        : (await _readTimelineArchive(
            _root,
            _directory,
            last,
            sealed: true,
          )).$1.terminalFingerprint;
    await _sealSourceAt(fingerprint);
    final capture = await LexiconApplicationWalCaptureV2._begin(
      rehearsalRoot: _root,
      databasePath: _source,
      outputRoot: _directory,
      expectedFingerprint: fingerprint,
      reserveArchive: budget == null ? null : _reserveArchive,
    );
    try {
      // Force a committed page with the existing version. The WAL header and
      // its salts identify this epoch even if its net logical change is zero.
      final db = _openWalConnection(_source, keepWal: true);
      try {
        final version =
            db.select('PRAGMA user_version').single.values.single as int;
        db.execute('PRAGMA synchronous=FULL; PRAGMA user_version=$version');
      } finally {
        db.dispose();
      }
      final seed = await capture.capture();
      if (seed.commits != 1 || seed.terminalFingerprint != fingerprint) {
        throw StateError('WAL epoch must start before business writes');
      }
      final digest = await _walManifestDigest(seed.directory);
      _db.execute(
        '''
        INSERT INTO wal_timeline_epochs(id,start_commit,baseline_fingerprint,seed,seed_sha256)
        VALUES(?,?,?,?,?)
      ''',
        [
          epochs.length + 1,
          end,
          fingerprint,
          p.relative(seed.directory, from: _directory),
          digest,
        ],
      );
      _capture = capture;
    } catch (_) {
      capture.close();
      rethrow;
    }
  }

  Future<void> _sealSourceAt(String fingerprint) async {
    final owner = await _timelineLock(_source);
    try {
      final db = _openWalConnection(_source, keepWal: true);
      try {
        db.execute('BEGIN IMMEDIATE');
        if (_walAudit(db)['fingerprint'] != fingerprint) {
          throw StateError(
            'WAL timeline source drifted after the sealed epoch',
          );
        }
        db.execute('ROLLBACK');
        _requireWalMode(db, 'DELETE');
      } finally {
        db.dispose();
      }
    } finally {
      owner.close();
    }
  }

  /// Leaves the active WAL intact for the next controller, including when
  /// closing after a recoverable error.
  void close() {
    if (_closed) return;
    if (_rotating) throw StateError('WAL timeline rotation in progress');
    _closed = true;
    try {
      _capture?.close();
      _capture = null;
    } finally {
      try {
        _db.dispose();
      } finally {
        _lock.close();
      }
    }
  }
}

/// Resolve a global commit against the sealed epoch ledger and restore it into
/// a new private database. The active application need not exist.
Future<String> replayLexiconApplicationWalTimelineV2({
  required String rehearsalRoot,
  required String timelineDirectory,
  required int commit,
  required String outputRoot,
}) => Isolate.run(() async {
  final root = await _walRehearsalRoot(rehearsalRoot);
  final directory = await _ownedWalDirectory(root, timelineDirectory);
  final output = await _ownedWalDirectory(root, outputRoot);
  final path = await _timelineFile(directory, create: false);
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  final Row? epoch;
  try {
    db.execute('BEGIN');
    final meta = _timelineMeta(db);
    epoch = _timelineEpochs(db, meta['initial_fingerprint'] as String)
        .where(
          (row) =>
              row['end_commit'] != null &&
              commit >= (row['start_commit'] as int) &&
              commit <= (row['end_commit'] as int),
        )
        .firstOrNull;
  } finally {
    db.dispose();
  }
  if (epoch == null) {
    throw StateError('WAL timeline commit has not been sealed');
  }
  final (archive, boundaries) = await _readTimelineArchive(
    root,
    directory,
    epoch,
    sealed: true,
  );
  return _writeWalReplay(
    output,
    archive,
    boundaries,
    commit - (epoch['start_commit'] as int) + 1,
    timeline: (epoch: epoch['id'] as int, commit: commit),
  );
});

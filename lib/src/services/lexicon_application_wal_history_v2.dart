import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import '../repositories/practice_writer_ownership.dart';
import 'lexicon_application_checkpoint_v2.dart';
import 'lexicon_shadow_audit_v2.dart';

part 'lexicon_application_wal_frames_v2.dart';
part 'lexicon_application_wal_replay_v2.dart';
part 'lexicon_application_wal_budget_v2.dart';
part 'lexicon_application_wal_timeline_v2.dart';
part 'lexicon_application_wal_timeline_store_v2.dart';

const _historyFormat = 'lexicon.application-wal-history.v1';
const _walManifestBytesLimit = 16 * 1024;

class LexiconApplicationWalArchiveV2 {
  const LexiconApplicationWalArchiveV2._(
    this.directory,
    this.commits,
    this.baselineFingerprint,
    this.terminalFingerprint,
    this._baseline,
    this._walEvidence,
  );

  final String directory, baselineFingerprint, terminalFingerprint;
  final int commits;
  final Map<String, Object?> _baseline, _walEvidence;
}

/// Keep this controller alive outside the processes that write the disposable
/// database. The reader prevents a checkpoint past the beginning of the epoch.
class LexiconApplicationWalCaptureV2 {
  LexiconApplicationWalCaptureV2._(
    this._source,
    this._directory,
    this._anchor,
    this._baseline,
    this._baselineFingerprint, {
    this._keepWal = false,
    this._recovering = false,
    this._reserveArchive,
  });

  final String _source, _directory, _baselineFingerprint;
  final Database _anchor;
  final Map<String, Object?> _baseline;
  final bool _keepWal, _recovering;
  final Future<void> Function(int bytes)? _reserveArchive;
  LexiconApplicationWalArchiveV2? _latest;
  bool _capturing = false, _closed = false;

  /// Start on a closed, sealed checkpoint before starting any writers.
  static Future<LexiconApplicationWalCaptureV2> begin({
    required String rehearsalRoot,
    required String databasePath,
    required String outputRoot,
  }) => _begin(
    rehearsalRoot: rehearsalRoot,
    databasePath: databasePath,
    outputRoot: outputRoot,
  );

  static Future<LexiconApplicationWalCaptureV2> _begin({
    required String rehearsalRoot,
    required String databasePath,
    required String outputRoot,
    String? expectedFingerprint,
    Future<void> Function(int bytes)? reserveArchive,
  }) async {
    final root = await _walRehearsalRoot(rehearsalRoot);
    final output = await _ownedWalDirectory(root, outputRoot);
    final source = await requireLexiconCheckpointFileV2(databasePath);
    if (!p.isWithin(root, source)) {
      throw StateError('WAL capture database escapes rehearsal');
    }
    final keepWal = expectedFingerprint != null;
    final input = await LexiconApplicationCheckpointV2.open(
      source,
      allowPracticeWriterLease: keepWal,
    );
    try {
      final fingerprint = input.audit['fingerprint'] as String;
      if (keepWal && fingerprint != expectedFingerprint) {
        throw StateError('WAL epoch baseline does not match its predecessor');
      }
      await input.verify();
      if (reserveArchive != null) {
        final page =
            input.db.select('PRAGMA page_size').single.values.single as int;
        await reserveArchive(
          (input.evidence['bytes'] as int) +
              _walHeaderBytes +
              _walFrameHeaderBytes +
              page +
              _walManifestBytesLimit,
        );
      }
      // Keep the practice ownership while replacing the initial reader with the
      // WAL anchor. Changing journal mode requires the old read tx to end first.
      input.db.execute('ROLLBACK');
      final anchor = _openWalConnection(source, keepWal: keepWal);
      try {
        _requireWalMode(anchor, 'WAL');
        anchor.execute('BEGIN');
        final baseline = _walAudit(anchor);
        if (baseline['fingerprint'] != fingerprint) {
          throw StateError('WAL baseline does not match the sealed database');
        }
        final liveWal = await _liveWalFile(source);
        if (liveWal != null && await liveWal.length() != 0) {
          throw StateError('WAL capture must start before its first write');
        }
        final directory = await Directory(output).createTemp('wal-capture-');
        final file = await File(
          source,
        ).copy(p.join(directory.path, 'baseline.sqlite'));
        return LexiconApplicationWalCaptureV2._(
          source,
          directory.path,
          anchor,
          await lexiconCheckpointEvidenceV2(file.path),
          fingerprint,
          keepWal: keepWal,
          reserveArchive: reserveArchive,
        );
      } catch (_) {
        anchor.dispose();
        rethrow;
      }
    } finally {
      input.close();
    }
  }

  Future<LexiconApplicationWalArchiveV2> capture({
    Future<void> Function()? beforePublish,
  }) async {
    if (_closed || _capturing) {
      throw StateError('WAL capture controller unavailable');
    }
    _capturing = true;
    try {
      final token = const Uuid().v4();
      final base = p.join(_directory, 'baseline.sqlite');
      await verifyLexiconCheckpointFileV2(base, _baseline);
      late Directory staging;
      final (commits, terminal) = await _freezePrefix((length) async {
        await _reserveArchive?.call(length + _walManifestBytesLimit);
        staging = await Directory(_directory).createTemp('.wal-$token-');
        return p.join(staging.path, 'committed.wal');
      });
      final prefix = p.join(staging.path, 'committed.wal');
      await _verifyPriorPrefix(prefix, commits);
      final recovered = p.join(staging.path, 'verification.sqlite');
      final verified = await _materializeWalState(
        base,
        prefix,
        await File(prefix).length(),
        recovered,
      );
      if (verified['fingerprint'] != terminal) {
        throw StateError('WAL archive does not reproduce the live database');
      }
      await File(recovered).delete();
      final evidence = await lexiconCheckpointEvidenceV2(prefix);
      final manifest = utf8.encode(
        jsonEncode({
          'format': _historyFormat,
          'baseline': _baseline,
          'wal': evidence,
          'commits': commits,
          'baseline_fingerprint': _baselineFingerprint,
          'terminal_fingerprint': terminal,
          'switch_allowed': false,
          'redistribution_allowed': false,
        }),
      );
      if (manifest.length > _walManifestBytesLimit) {
        throw StateError('WAL history manifest limit');
      }
      await File(
        p.join(staging.path, 'history.json'),
      ).writeAsBytes(manifest, flush: true);
      await beforePublish?.call();
      await verifyLexiconCheckpointFileV2(base, _baseline);
      await verifyLexiconCheckpointFileV2(prefix, evidence);
      final directory = await staging.rename(p.join(_directory, 'w-$token'));
      return _latest = LexiconApplicationWalArchiveV2._(
        directory.path,
        commits,
        _baselineFingerprint,
        terminal,
        _baseline,
        evidence,
      );
    } finally {
      _capturing = false;
    }
  }

  Future<(int, String)> _freezePrefix(
    Future<String> Function(int length) prepareDestination,
  ) async {
    final reader = _openWalConnection(_source, keepWal: _keepWal);
    try {
      final barrier = _openWalConnection(_source, keepWal: _keepWal);
      late int commits;
      try {
        barrier.execute('PRAGMA busy_timeout=250; BEGIN IMMEDIATE');
        if (barrier.select('PRAGMA journal_mode').single.values.single !=
            'wal') {
          throw StateError('WAL capture journal mode changed');
        }
        final wal = await _liveWalFile(_source);
        final index = wal == null
            ? (boundaries: [0], committedFrames: 0)
            : _walCommitIndex(wal, _baseline['bytes'] as int);
        if (_recovering) {
          // The original reader is gone. A passive checkpoint could now
          // backfill the WAL, making an interrupted recovery impossible to retry.
          if (jsonEncode(await lexiconCheckpointEvidenceV2(_source)) !=
              jsonEncode(_baseline)) {
            throw StateError('Interrupted WAL no longer has its original base');
          }
        } else {
          _checkLiveWalEnd(reader, index.committedFrames);
        }
        final boundaries = index.boundaries;
        commits = boundaries.length - 1;
        // Pin the corresponding reader before releasing the write reservation.
        // The complete database audit can then run independently of writers.
        reader.execute('BEGIN');
        reader.select('SELECT 1 FROM sqlite_master LIMIT 1');
        final destination = await prepareDestination(boundaries.last);
        await _copyWalPrefix(wal, boundaries.last, destination);
      } finally {
        barrier.dispose();
      }
      return (commits, _walAudit(reader)['fingerprint'] as String);
    } finally {
      reader.dispose();
    }
  }

  Future<void> _verifyPriorPrefix(String path, int commits) async {
    final prior = _latest;
    if (prior == null) return;
    final bytes = prior._walEvidence['bytes'] as int;
    if (commits < prior.commits ||
        await File(path).length() < bytes ||
        (await sha256.bind(File(path).openRead(0, bytes)).first).toString() !=
            prior._walEvidence['sha256']) {
      throw StateError('WAL capture no longer extends the published prefix');
    }
  }

  void close() {
    if (_closed) return;
    if (_capturing) throw StateError('WAL capture is in progress');
    _closed = true;
    _anchor.dispose();
  }
}

void _checkLiveWalEnd(Database db, int frames) {
  final status = db.select('PRAGMA wal_checkpoint(PASSIVE)').single;
  if (status['busy'] != 0 || status['checkpointed'] != 0) {
    throw StateError('WAL baseline reader did not retain the log');
  }
  if (frames != status['log']) {
    throw StateError('WAL prefix does not reach the last SQLite commit');
  }
}

Database _openWalConnection(String source, {required bool keepWal}) {
  final db = sqlite3.open(source, mode: OpenMode.readWrite);
  try {
    if (keepWal) {
      const noCheckpointOnClose = 1006; // SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE
      db.config.setIntConfig(noCheckpointOnClose, 1);
      db.execute('PRAGMA wal_autocheckpoint=0');
    }
    return db;
  } catch (_) {
    db.dispose();
    rethrow;
  }
}

Map<String, Object?> _walAudit(Database db) =>
    auditLexiconApplicationStateV2(db, allowPracticeWriterLease: true);

void _requireWalMode(Database db, String mode) {
  if (db.select('PRAGMA journal_mode=$mode').single.values.single !=
      mode.toLowerCase()) {
    throw StateError('Cannot switch to $mode journal mode');
  }
}

Future<String> _walRehearsalRoot(String path) async {
  final root = await Directory(path).resolveSymbolicLinks();
  final marker = await requireLexiconCheckpointFileV2(
    p.join(root, '.practice-process-test'),
  );
  if (!p.isWithin(root, marker)) throw StateError('WAL rehearsal marker');
  return root;
}

Future<String> _ownedWalDirectory(String root, String path) async {
  final directory = await Directory(path).resolveSymbolicLinks();
  if (!p.isWithin(root, directory) ||
      !p.equals(directory, p.normalize(p.absolute(path)))) {
    throw StateError('WAL directory escapes rehearsal');
  }
  return directory;
}

Future<File?> _liveWalFile(String source) async {
  final path = '$source-wal';
  if (await FileSystemEntity.type(path, followLinks: false) ==
      FileSystemEntityType.notFound) {
    return null;
  }
  return File(await requireLexiconCheckpointFileV2(path));
}

Future<void> _copyWalPrefix(File? file, int length, String destination) async {
  final target = await File(destination).open(mode: FileMode.write);
  try {
    if (length != 0) {
      await for (final bytes in file!.openRead(0, length)) {
        await target.writeFrom(bytes);
      }
    }
    await target.flush();
  } finally {
    await target.close();
  }
  if (await File(destination).length() != length) {
    throw StateError('WAL prefix copy did not reach its commit boundary');
  }
}

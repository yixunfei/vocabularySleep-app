part of 'lexicon_application_wal_history_v2.dart';

/// Materialize the state after exactly [commits] transactions from the epoch
/// baseline. Selecting an earlier count recovers an earlier committed state.
/// The live application and all archive files remain untouched.
Future<String> replayLexiconApplicationWalV2({
  required String rehearsalRoot,
  required String archiveDirectory,
  required int commits,
  required String outputRoot,
}) => Isolate.run(
  () => _replayWal(rehearsalRoot, archiveDirectory, commits, outputRoot),
);

Future<String> _replayWal(
  String rehearsal,
  String archiveDirectory,
  int commits,
  String outputRoot,
) async {
  final root = await _walRehearsalRoot(rehearsal);
  final output = await _ownedWalDirectory(root, outputRoot);
  final (archive, boundaries) = await _readWalArchive(root, archiveDirectory);
  return _writeWalReplay(output, archive, boundaries, commits);
}

Future<String> _writeWalReplay(
  String output,
  LexiconApplicationWalArchiveV2 archive,
  List<int> boundaries,
  int commits, {
  ({int epoch, int commit})? timeline,
}) async {
  if (commits < 0 || commits > archive.commits) {
    throw StateError('Invalid WAL history commit boundary');
  }
  final base = p.join(p.dirname(archive.directory), 'baseline.sqlite');
  final wal = p.join(archive.directory, 'committed.wal');
  final token = const Uuid().v4();
  final staging = await Directory(output).createTemp('.wr-$token-');
  final database = p.join(staging.path, 'application.sqlite');
  final audit = await _materializeWalState(
    base,
    wal,
    boundaries[commits],
    database,
  );
  final fingerprint = audit['fingerprint'];
  if ((commits == 0 && fingerprint != archive.baselineFingerprint) ||
      (commits == archive.commits &&
          fingerprint != archive.terminalFingerprint)) {
    throw StateError('WAL replay endpoint mismatch');
  }
  await verifyLexiconCheckpointFileV2(base, archive._baseline);
  await verifyLexiconCheckpointFileV2(wal, archive._walEvidence);
  await File(p.join(staging.path, 'replay.json')).writeAsString(
    jsonEncode({
      'format': 'lexicon.application-wal-replay.v1',
      'commits': commits,
      if (timeline != null)
        'timeline': {'epoch': timeline.epoch, 'commit': timeline.commit},
      'fingerprint': fingerprint,
      'database': await lexiconCheckpointEvidenceV2(database),
      'switch_allowed': false,
    }),
    flush: true,
  );
  return (await staging.rename(p.join(output, 'wr-$token'))).path;
}

Future<(LexiconApplicationWalArchiveV2, List<int>)> _readWalArchive(
  String root,
  String archiveDirectory, {
  String? manifestSha256,
}) async {
  final archive = await _ownedWalDirectory(root, archiveDirectory);
  final name = p.basename(archive);
  if (!name.startsWith('w-') ||
      !Uuid.isValidUUID(fromString: name.substring(2))) {
    throw StateError('WAL archive is not published');
  }
  final manifestPath = await requireLexiconCheckpointFileV2(
    p.join(archive, 'history.json'),
  );
  final manifestFile = File(manifestPath);
  if (await manifestFile.length() > _walManifestBytesLimit) {
    throw StateError('WAL history manifest limit');
  }
  final bytes = await manifestFile.readAsBytes();
  if (bytes.length > _walManifestBytesLimit ||
      (manifestSha256 != null &&
          sha256.convert(bytes).toString() != manifestSha256)) {
    throw StateError('WAL history manifest evidence mismatch');
  }
  final manifest = jsonDecode(utf8.decode(bytes)) as Map;
  if (manifest['format'] != _historyFormat ||
      manifest['switch_allowed'] != false ||
      manifest['redistribution_allowed'] != false) {
    throw StateError('Unsupported WAL history archive');
  }
  final base = p.join(p.dirname(archive), 'baseline.sqlite');
  final wal = p.join(archive, 'committed.wal');
  final baseEvidence = (manifest['baseline'] as Map).cast<String, Object?>();
  final walEvidence = (manifest['wal'] as Map).cast<String, Object?>();
  await verifyLexiconCheckpointFileV2(base, baseEvidence);
  await verifyLexiconCheckpointFileV2(wal, walEvidence);
  final boundaries = _walCommitIndex(
    File(wal),
    baseEvidence['bytes'] as int,
  ).boundaries;
  if (boundaries.last != walEvidence['bytes'] ||
      boundaries.length - 1 != manifest['commits']) {
    throw StateError('Invalid WAL history commit boundary');
  }
  return (
    LexiconApplicationWalArchiveV2._(
      archive,
      boundaries.length - 1,
      manifest['baseline_fingerprint'] as String,
      manifest['terminal_fingerprint'] as String,
      baseEvidence,
      walEvidence,
    ),
    boundaries,
  );
}

Future<Map<String, Object?>> _materializeWalState(
  String baseline,
  String wal,
  int prefixBytes,
  String database,
) async {
  await File(baseline).copy(database);
  if (prefixBytes != 0) {
    await _copyWalPrefix(File(wal), prefixBytes, '$database-wal');
  }
  final db = sqlite3.open(database, mode: OpenMode.readWrite);
  try {
    _requireWalMode(db, 'DELETE');
    db.execute('BEGIN');
    return _walAudit(db);
  } finally {
    db.dispose();
  }
}

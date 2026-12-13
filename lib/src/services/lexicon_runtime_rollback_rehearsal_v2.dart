part of 'lexicon_runtime_selection_v2.dart';

const _rollbackSelectionsTable = 'runtime_rehearsal_rollbacks';

bool _hasRuntimeTable(Database ledger, String table) => ledger.select(
  "SELECT 1 FROM sqlite_master WHERE type='table' AND name=?",
  [table],
).isNotEmpty;

Row? _rollbackSelection(Database ledger, int generation) =>
    _rehearsalReceipt(ledger, generation, _rollbackSelectionsTable);

Row? _rehearsalReceipt(Database ledger, int generation, String table) {
  if (!_hasRuntimeTable(ledger, table)) return null;
  return ledger.select(
    'SELECT source_sha256,manifest_sha256 FROM $table WHERE generation=?',
    [generation],
  ).singleOrNull;
}

String _rehearsalTable(LexiconRehearsalPreviewV2 preview) => switch (preview) {
  LexiconForwardRehearsalPreviewV2() => _forwardSelectionsTable,
  LexiconRollbackRehearsalPreviewV2() => _rollbackSelectionsTable,
};

extension LexiconRuntimeRollbackRehearsalV2 on LexiconRuntimeSelectionV2 {
  /// The rehearsal bootstrap must retain this root lease until every app-owned
  /// connection and worker has closed. Selection uses the same OS mutex.
  Future<PracticeWriterOwnership> acquireRehearsalRuntime() async {
    await _insideFile(p.join(root, '.practice-process-test'));
    final path = await _insideFile(_path);
    final mutexPath = '$path.practice-owner.sqlite';
    if (await FileSystemEntity.type(mutexPath, followLinks: false) !=
        FileSystemEntityType.notFound) {
      await _insideFile(mutexPath);
    }
    return PracticeWriterOwnership.acquire(path);
  }

  Future<LexiconRollbackRehearsalPreviewV2> prepareRollbackRehearsal(
    String candidateDirectory,
  ) async {
    final owner = await acquireRehearsalRuntime();
    try {
      final source = await openLocation();
      if (source.isRollbackRehearsal || source.isLegacyRehearsal) {
        throw StateError('Rollback rehearsal requires a canonical source');
      }
      final directory = await _insideDirectory(candidateDirectory);
      final input = await LexiconApplicationCheckpointV2.open(
        source.databasePath,
      );
      try {
        return await _reviewRollbackRehearsal(source, input, directory);
      } finally {
        input.close();
      }
    } finally {
      owner.close();
    }
  }

  Future<int> confirmRollbackRehearsal(
    LexiconRollbackRehearsalPreviewV2 preview,
    String requestId,
  ) => _confirmRehearsal(preview, requestId);

  Future<int> _confirmRehearsal(
    LexiconRehearsalPreviewV2 preview,
    String requestId,
  ) async {
    if (!Uuid.isValidUUID(fromString: requestId)) {
      throw ArgumentError('Invalid rehearsal request');
    }
    final forward = preview is LexiconForwardRehearsalPreviewV2;
    final owner = await acquireRehearsalRuntime();
    try {
      final directory = await _insideDirectory(preview.directory);
      final relative = p.relative(
        p.join(directory, 'application.sqlite'),
        from: root,
      );
      final ledger = _openLedger();
      try {
        final prior = _readRehearsalReceipt(
          ledger,
          preview,
          requestId,
          relative,
        );
        if (prior != null) return prior;
        final source = await openLocation();
        if (source.generation != preview.expectedGeneration ||
            source.isLegacyRehearsal != forward ||
            source.isRollbackRehearsal) {
          throw StateError('Rehearsal source generation changed');
        }
        final input = await LexiconApplicationCheckpointV2.open(
          source.databasePath,
        );
        try {
          // The rollback artifact verifier opens and closes the candidate.
          final rollbackReview = forward
              ? null
              : await _reviewRollbackRehearsal(source, input, directory);
          await _insideDirectory(p.join(directory, 'content'));
          final candidate = await LexiconApplicationCheckpointV2.open(
            p.join(directory, 'application.sqlite'),
          );
          try {
            final reviewed =
                rollbackReview ??
                await _reviewForwardRehearsal(source, input, candidate);
            if (reviewed.sourceSha256 != preview.sourceSha256 ||
                reviewed.databaseSha256 != preview.databaseSha256 ||
                reviewed.manifestSha256 != preview.manifestSha256) {
              throw StateError('Rehearsal preview changed');
            }
            if (candidate.evidence['sha256'] != preview.databaseSha256) {
              throw StateError('Rehearsal candidate changed');
            }
            await input.verify();
            await candidate.verify();
            final manifestSha256 = forward
                ? await _adoptionManifestSha(directory)
                : (await _readRollbackRehearsalManifest(directory)).$2;
            if (manifestSha256 != preview.manifestSha256) {
              throw StateError('Rehearsal manifest changed before selection');
            }
            return _commitRehearsal(
              ledger,
              source,
              preview,
              requestId,
              relative,
              directory,
            );
          } finally {
            candidate.close();
          }
        } finally {
          input.close();
        }
      } finally {
        if (!ledger.autocommit) ledger.execute('ROLLBACK');
        ledger.dispose();
      }
    } finally {
      owner.close();
    }
  }

  Future<LexiconRollbackRehearsalPreviewV2> _reviewRollbackRehearsal(
    LexiconRuntimeLocationV2 source,
    LexiconApplicationCheckpointV2 input,
    String directory,
  ) async {
    await _insideDirectory(p.join(directory, 'content'));
    final manifest = await _readRollbackRehearsalManifest(directory);
    if (jsonEncode(manifest.$1['canonical_checkpoint']) !=
        jsonEncode(input.evidence)) {
      throw StateError(
        'Rollback rehearsal requires the archived canonical endpoint',
      );
    }
    await verifyLexiconLegacyRollbackV2(directory);
    if ((await _readRollbackRehearsalManifest(directory)).$2 != manifest.$2) {
      throw StateError('Rollback manifest changed during review');
    }
    await input.verify();
    return LexiconRollbackRehearsalPreviewV2(
      directory: directory,
      expectedGeneration: source.generation,
      sourceSha256: input.evidence['sha256'] as String,
      databaseSha256: (manifest.$1['application'] as Map)['sha256'] as String,
      manifestSha256: manifest.$2,
    );
  }

  int _commitRehearsal(
    Database ledger,
    LexiconRuntimeLocationV2 source,
    LexiconRehearsalPreviewV2 preview,
    String requestId,
    String relative,
    String directory,
  ) {
    ledger.execute('PRAGMA foreign_keys=ON; BEGIN IMMEDIATE');
    final prior = _readRehearsalReceipt(ledger, preview, requestId, relative);
    if (prior != null) {
      ledger.execute('COMMIT');
      return prior;
    }
    final current = _currentLocation(ledger);
    if (current.generation != preview.expectedGeneration ||
        current.isLegacyRehearsal != source.isLegacyRehearsal ||
        current.isRollbackRehearsal ||
        !p.equals(current.databasePath, source.databasePath) ||
        !p.equals(current.contentRoot, source.contentRoot)) {
      throw StateError('Rehearsal source generation changed');
    }
    final table = _rehearsalTable(preview);
    ledger.execute('''
      CREATE TABLE IF NOT EXISTS $table(
        generation INTEGER PRIMARY KEY REFERENCES runtime_selections(generation),
        source_sha256 TEXT NOT NULL,manifest_sha256 TEXT NOT NULL);
    ''');
    final next = current.generation + 1;
    ledger.execute('INSERT INTO runtime_selections VALUES (?,?,?,?,?,?)', [
      next,
      relative,
      p.relative(p.join(directory, 'content'), from: root),
      requestId,
      current.generation,
      preview.databaseSha256,
    ]);
    ledger.execute('INSERT INTO $table VALUES (?,?,?)', [
      next,
      preview.sourceSha256,
      preview.manifestSha256,
    ]);
    ledger.execute('COMMIT');
    return next;
  }

  int? _readRehearsalReceipt(
    Database ledger,
    LexiconRehearsalPreviewV2 preview,
    String requestId,
    String relative,
  ) {
    final row = ledger.select(
      'SELECT * FROM runtime_selections WHERE request_id=?',
      [requestId],
    ).singleOrNull;
    if (row == null) return null;
    final generation = row['generation'] as int;
    final receipt = _rehearsalReceipt(
      ledger,
      generation,
      _rehearsalTable(preview),
    );
    if (receipt == null ||
        row['database_path'] != relative ||
        row['expected_generation'] != preview.expectedGeneration ||
        row['database_sha256'] != preview.databaseSha256 ||
        receipt['source_sha256'] != preview.sourceSha256 ||
        receipt['manifest_sha256'] != preview.manifestSha256) {
      throw StateError('Rehearsal request identity mismatch');
    }
    return generation;
  }

  Future<void> _checkSelectedRollback(
    LexiconRuntimeLocationV2 location,
    Database database,
    Row receipt,
  ) async {
    await _insideFile(p.join(root, '.practice-process-test'));
    final directory = p.dirname(location.databasePath);
    if (!p.equals(location.contentRoot, p.join(directory, 'content')) ||
        database
            .select(
              "SELECT 1 FROM sqlite_master WHERE type='table' AND name='lexicon_rollback_meta'",
            )
            .isEmpty ||
        (await _readRollbackRehearsalManifest(directory)).$2 !=
            receipt['manifest_sha256']) {
      throw StateError(
        'Selected rollback rehearsal does not match its receipt',
      );
    }
  }

  Future<(Map, String)> _readRollbackRehearsalManifest(String directory) async {
    final path = await _insideFile(p.join(directory, 'rollback.json'));
    final file = File(path);
    if (await file.length() > 8 * 1024 * 1024) {
      throw StateError('Rollback manifest limit');
    }
    final bytes = await file.readAsBytes();
    final manifest = jsonDecode(utf8.decode(bytes)) as Map;
    if (manifest['format'] != 'lexicon.legacy-rollback.v4' ||
        manifest['switch_allowed'] != false ||
        manifest['redistribution_allowed'] != false) {
      throw StateError('Unsupported isolated rollback manifest');
    }
    return (manifest, sha256.convert(bytes).toString());
  }
}

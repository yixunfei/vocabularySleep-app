part of 'lexicon_shadow_preparation_v2.dart';

Future<LexiconShadowCollectionOriginsV2>
createLexiconShadowCollectionOriginsV2({
  required String adoptionDirectory,
  required String outputRoot,
  String? claimsPath,
}) => Isolate.run(
  () => _createCollectionOrigins(adoptionDirectory, outputRoot, claimsPath),
);

Future<LexiconShadowCollectionOriginsV2> _createCollectionOrigins(
  String root,
  String output,
  String? claims,
) async {
  final source = await _CollectionOriginSource.open(root);
  Directory? staging;
  try {
    final parent = await Directory(output).resolveSymbolicLinks();
    final token = const Uuid().v4().replaceAll('-', '');
    staging = await Directory(parent).createTemp('.co-$token-');
    final path = p.join(staging.path, 'origins.sqlite');
    final db = sqlite3.open(path);
    try {
      _initializeCollectionOrigins(db, source);
      if (claims != null) {
        final frozen = p.join(staging.path, 'claims.jsonl');
        final original = await _regularShadowFile(claims);
        final evidence = await _shadowFileEvidence(original);
        await _copyMappingClaims(claims, frozen);
        await _verifyShadowFileEvidence(original, evidence);
        await _verifyShadowFileEvidence(frozen, evidence);
        await _applyCollectionOriginClaims(db, source, frozen);
      }
      _finishCollectionOrigins(db);
    } finally {
      db.dispose();
    }
    await source.verify();
    final manifest = {
      'format': 'lexicon.collection-origins.v1',
      'adoption_directory': source.root,
      'dependencies': source.evidence,
      'ledger': await _shadowFileEvidence(path),
      'claims': claims == null
          ? null
          : await _shadowFileEvidence(p.join(staging.path, 'claims.jsonl')),
      'merge_allowed': false,
      'switch_allowed': false,
    };
    await File(
      p.join(staging.path, 'origins.json'),
    ).writeAsString(jsonEncode(manifest), flush: true);
    final destination = p.join(parent, 'co-$token');
    await staging.rename(destination);
    return _collectionOriginsResult(destination);
  } finally {
    source.close();
  }
}

Future<LexiconShadowCollectionOriginsV2> reopenLexiconShadowCollectionOriginsV2(
  String directory,
) => Isolate.run(() async {
  final manifestPath = await _regularShadowFile(
    p.join(directory, 'origins.json'),
  );
  final root = p.dirname(manifestPath);
  final manifest = await _contentReadJson(manifestPath);
  if (manifest['format'] != 'lexicon.collection-origins.v1' ||
      manifest['merge_allowed'] != false ||
      manifest['switch_allowed'] != false) {
    throw StateError('Unsupported collection origin contract');
  }
  await _verifyShadowFileEvidence(
    await _regularShadowFile(p.join(root, 'origins.sqlite')),
    manifest['ledger'] as Map,
  );
  if (manifest['claims'] != null) {
    await _verifyShadowFileEvidence(
      await _regularShadowFile(p.join(root, 'claims.jsonl')),
      manifest['claims'] as Map,
    );
  }
  final source = await _CollectionOriginSource.open(
    manifest['adoption_directory'] as String,
  );
  try {
    if (jsonEncode(source.evidence) != jsonEncode(manifest['dependencies'])) {
      throw StateError('Collection origin dependencies changed');
    }
    await source.verify();
  } finally {
    source.close();
  }
  return _collectionOriginsResult(root);
});

LexiconShadowCollectionOriginsV2 _collectionOriginsResult(String root) {
  final db = sqlite3.open(
    p.join(root, 'origins.sqlite'),
    mode: OpenMode.readOnly,
  );
  try {
    if (db.select('PRAGMA integrity_check').single.values.single != 'ok' ||
        db.select('PRAGMA foreign_key_check').isNotEmpty) {
      throw StateError('Collection origin ledger integrity');
    }
    final row = db
        .select(
          'SELECT count(*) AS n,count(source_word_id) AS claimed FROM origins',
        )
        .single;
    return LexiconShadowCollectionOriginsV2(
      root,
      row['n'] as int,
      row['claimed'] as int,
      (row['n'] as int) - (row['claimed'] as int),
    );
  } finally {
    db.dispose();
  }
}

class _CollectionOriginSource {
  _CollectionOriginSource(
    this.root,
    this.owner,
    this.db,
    this.input,
    this.identity,
    this.manifest,
    this.stage,
    this.evidence,
  );
  final String root;
  final PracticeWriterOwnership owner;
  final Database db, input, identity;
  final Map manifest, stage, evidence;

  static Future<_CollectionOriginSource> open(String directory) async {
    final path = await _regularShadowFile(p.join(directory, 'adoption.json'));
    final root = p.dirname(path);
    final manifest = await _contentReadJson(path),
        stage = await _contentReadJson(p.join(root, 'stage.json'));
    _validateAdoptionManifest(root, manifest);
    final owner = PracticeWriterOwnership.acquire(
      await _regularShadowFile(p.join(root, 'application.sqlite')),
    );
    Database? db, input, identity;
    try {
      final evidence = <String, Object?>{};
      for (final name in [
        'adoption.json',
        'application.sqlite',
        'input.sqlite',
        'identity.sqlite',
        'stage.json',
      ]) {
        final file = await _regularShadowFile(p.join(root, name));
        evidence[name] = await _shadowFileEvidence(file);
        await _verifyShadowFileEvidence(file, evidence[name] as Map);
      }
      db = sqlite3.open(
        p.join(root, 'application.sqlite'),
        mode: OpenMode.readOnly,
      )..execute('PRAGMA foreign_keys=ON; BEGIN');
      input = sqlite3.open(
        p.join(root, 'input.sqlite'),
        mode: OpenMode.readOnly,
      )..execute('BEGIN');
      identity = sqlite3.open(
        p.join(root, 'identity.sqlite'),
        mode: OpenMode.readOnly,
      )..execute('BEGIN');
      final source = _CollectionOriginSource(
        root,
        owner,
        db,
        input,
        identity,
        manifest,
        stage,
        evidence,
      );
      await source.verify();
      if (_adoptionResult(root, db).phase != 'references_ready') {
        throw StateError('Collection origins require completed adoption');
      }
      return source;
    } catch (_) {
      db?.dispose();
      input?.dispose();
      identity?.dispose();
      owner.close();
      rethrow;
    }
  }

  Future<void> verify() async {
    for (final entry in evidence.entries) {
      await _verifyShadowFileEvidence(
        p.join(root, entry.key as String),
        entry.value as Map,
      );
    }
    await _verifyAdoptionFiles(root, manifest, stage);
    await _verifyAdoptionMediaFiles(db, root, manifest);
    await _verifyContentDependencies(root, {
      ...stage,
      'directory': root,
    }, identity);
    _validateAdoptionDatabase(db, input, identity, manifest, stage);
    _verifyAdoptionPractice(db, manifest, _adoptionPracticeGate(input));
  }

  void close() {
    db.dispose();
    input.dispose();
    identity.dispose();
    owner.close();
  }
}

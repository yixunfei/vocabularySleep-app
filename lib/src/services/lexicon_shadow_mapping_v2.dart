part of 'lexicon_shadow_preparation_v2.dart';

const _mappingRules = 'legacy-identity-evidence.v1';

Future<LexiconShadowMappingV2> runLexiconShadowMappingV2({
  required String preparationDirectory,
  required String outputRoot,
  List<LexiconShadowBookSelectionV2> books = const [],
  String? claimsPath,
}) {
  final frozen = List<LexiconShadowBookSelectionV2>.of(books);
  return Isolate.run(
    () => prepareLexiconShadowMappingV2(
      preparationDirectory: preparationDirectory,
      outputRoot: outputRoot,
      books: frozen,
      claimsPath: claimsPath,
    ),
  );
}

/// Produces a separate identity ledger; neither application copy is modified.
Future<LexiconShadowMappingV2> prepareLexiconShadowMappingV2({
  required String preparationDirectory,
  required String outputRoot,
  List<LexiconShadowBookSelectionV2> books = const [],
  String? claimsPath,
  Future<void> Function(String stage)? onStage,
}) async {
  if (books.length > 1024) throw ArgumentError('Mapping book count limit');
  final frozenBooks = List<LexiconShadowBookSelectionV2>.of(books);
  final prepared = await _reopenShadowPreparation(preparationDirectory);
  final preparationFile = p.join(prepared.directory, 'preparation.json');
  final preparationEvidence = await _shadowFileEvidence(preparationFile);
  final root = await Directory(outputRoot).resolveSymbolicLinks();
  final staging = await Directory(
    root,
  ).createTemp('.shadow-map-${const Uuid().v4().replaceAll('-', '')}-');
  final ledgerPath = p.join(staging.path, 'mapping.sqlite');
  final counts = await _buildMappingLedger(
    prepared,
    staging.path,
    frozenBooks,
    claimsPath,
    onStage,
  );
  final ledgerEvidence = await _shadowFileEvidence(ledgerPath);
  final copiedClaims = p.join(staging.path, 'claims.jsonl');
  final claimsEvidence = claimsPath == null
      ? null
      : await _shadowFileEvidence(copiedClaims);
  await onStage?.call('mapped');
  // Recheck all immutable dependencies after asynchronous work and callbacks.
  await _reopenShadowPreparation(prepared.directory);
  await _verifyShadowFileEvidence(preparationFile, preparationEvidence);
  await _verifyShadowFileEvidence(ledgerPath, ledgerEvidence);
  if (claimsEvidence != null) {
    await _verifyShadowFileEvidence(copiedClaims, claimsEvidence);
  }
  final check = sqlite3.open(ledgerPath, mode: OpenMode.readOnly);
  try {
    await _verifyMappingPackages(check);
  } finally {
    check.dispose();
  }
  final manifest = {
    'format': 'lexicon.shadow-mapping.v1',
    'rules': _mappingRules,
    'phase': 'identity_review',
    'preparation_directory': prepared.directory,
    'preparation': preparationEvidence,
    'input_fingerprint': prepared.sourceFingerprint,
    'ledger': ledgerEvidence,
    'claims': claimsEvidence,
    'counts': counts,
    'switch_allowed': false,
    'redistribution_allowed': false,
  };
  final manifestBytes = utf8.encode(jsonEncode(manifest));
  if (manifestBytes.length > _shadowManifestLimit) {
    throw StateError('Mapping manifest size limit');
  }
  await File(
    p.join(staging.path, 'mapping.json'),
  ).writeAsBytes(manifestBytes, flush: true);
  final destination = p.join(root, 'm${const Uuid().v4().replaceAll('-', '')}');
  if (await FileSystemEntity.type(destination, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw StateError('Mapping destination already exists');
  }
  await staging.rename(destination);
  return _mappingResult(destination, counts);
}

Future<LexiconShadowMappingV2> reopenLexiconShadowMappingV2(String directory) =>
    Isolate.run(() => _reopenMapping(directory));

Future<LexiconShadowMappingV2> _reopenMapping(String directory) async {
  final path = await _regularShadowFile(p.join(directory, 'mapping.json'));
  if (await File(path).length() > _shadowManifestLimit) {
    throw StateError('Mapping manifest size limit');
  }
  final m = jsonDecode(await File(path).readAsString()) as Map;
  if (m['format'] != 'lexicon.shadow-mapping.v1' ||
      m['rules'] != _mappingRules ||
      m['phase'] != 'identity_review' ||
      m['switch_allowed'] != false ||
      m['redistribution_allowed'] != false) {
    throw StateError('Unsupported mapping manifest');
  }
  final prepared = await _reopenShadowPreparation(
    m['preparation_directory'] as String,
  );
  if (prepared.sourceFingerprint != m['input_fingerprint']) {
    throw StateError('Mapping input fingerprint mismatch');
  }
  await _verifyShadowFileEvidence(
    p.join(prepared.directory, 'preparation.json'),
    m['preparation'] as Map,
  );
  final root = p.dirname(path);
  final ledgerPath = await _regularShadowFile(p.join(root, 'mapping.sqlite'));
  await _verifyShadowFileEvidence(ledgerPath, m['ledger'] as Map);
  if (m['claims'] != null) {
    final claims = await _regularShadowFile(p.join(root, 'claims.jsonl'));
    await _verifyShadowFileEvidence(claims, m['claims'] as Map);
  } else if (await FileSystemEntity.type(
        p.join(root, 'claims.jsonl'),
        followLinks: false,
      ) !=
      FileSystemEntityType.notFound) {
    throw StateError('Unexpected mapping claims');
  }
  final db = sqlite3.open(ledgerPath, mode: OpenMode.readOnly);
  try {
    _checkMappingLedger(db, prepared.sourceFingerprint);
    await _verifyMappingPackages(db);
    final counts = _mappingCounts(db);
    if (jsonEncode(counts) != jsonEncode(m['counts'])) {
      throw StateError('Mapping counts mismatch');
    }
    return _mappingResult(root, counts);
  } finally {
    db.dispose();
  }
}

LexiconShadowMappingV2 _mappingResult(String path, Map<String, int> counts) =>
    LexiconShadowMappingV2(
      directory: path,
      wordCount: counts['words']!,
      boundCount: counts['bound']!,
      quarantineCount: counts['quarantine']!,
    );

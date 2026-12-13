part of 'lexicon_shadow_preparation_v2.dart';

void _validateContentManifest(String directory, Map manifest) {
  if (manifest['format'] != 'lexicon.shadow-content.v1' ||
      manifest['rules'] != _contentRules ||
      manifest['directory'] != directory ||
      manifest['switch_allowed'] != false ||
      manifest['redistribution_allowed'] != false ||
      manifest['packages'] is! List ||
      (manifest['packages'] as List).length > 1024) {
    throw StateError('Unsupported content job manifest');
  }
}

String _contentPackagePath(String directory, Map package) {
  LexiconPackageManifestV2.identity(package['book_id']);
  if (package['package_id'] is! String ||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(package['package_id'] as String)) {
    throw StateError('Invalid frozen package ID');
  }
  return p.join(
    directory,
    'content',
    'versions',
    package['book_id'] as String,
    package['package_id'] as String,
  );
}

Future<void> _verifyContentDependencies(
  String root,
  Map manifest,
  Database identity, {
  LexiconApplicationCheckpointV2? heldSource,
}) async {
  _validateContentManifest(root, manifest);
  final prepared = await _reopenShadowPreparation(
    manifest['preparation_directory'] as String,
    heldSource: heldSource,
  );
  await _verifyShadowFileEvidence(
    p.join(prepared.directory, 'preparation.json'),
    manifest['preparation'] as Map,
  );
  final preparation = await _contentReadJson(
    p.join(prepared.directory, 'preparation.json'),
  );
  _requireShadowFingerprint(
    preparation['input'] as Map,
    manifest['input'] as Map,
  );
  final identityPath = await _regularShadowFile(
    p.join(root, 'identity.sqlite'),
  );
  final identityManifestPath = await _regularShadowFile(
    p.join(root, 'identity_manifest.json'),
  );
  await _verifyShadowFileEvidence(identityPath, manifest['identity'] as Map);
  await _verifyShadowFileEvidence(
    identityManifestPath,
    manifest['identity_manifest'] as Map,
  );
  final im = await _contentReadJson(identityManifestPath);
  if (im['format'] != 'lexicon.shadow-mapping.v1' ||
      im['rules'] != _mappingRules ||
      im['phase'] != 'identity_review' ||
      im['input_fingerprint'] != prepared.sourceFingerprint ||
      im['switch_allowed'] != false ||
      im['redistribution_allowed'] != false ||
      jsonEncode(im['ledger']) != jsonEncode(manifest['identity']) ||
      jsonEncode(im['counts']) != jsonEncode(_mappingCounts(identity))) {
    throw StateError('Frozen identity manifest mismatch');
  }
  _checkMappingLedger(identity, prepared.sourceFingerprint);
  final packages = (manifest['packages'] as List).cast<Map>();
  final books = identity.select(
    'SELECT * FROM books WHERE book_id IS NOT NULL ORDER BY old_book_id',
  );
  if (books.length != packages.length) {
    throw StateError('Frozen package inventory mismatch');
  }
  for (var i = 0; i < packages.length; i++) {
    final package = packages[i], book = books[i];
    if (package['old_book_id'] != book['old_book_id'] ||
        package['book_id'] != book['book_id'] ||
        package['package_id'] != book['package_id']) {
      throw StateError('Frozen package binding mismatch');
    }
    final path = _contentPackagePath(root, package);
    if (!p.equals(path, await Directory(path).resolveSymbolicLinks())) {
      throw StateError('Frozen package directory boundary');
    }
    final checked = await LexiconPackageVerifierV2.verify(path);
    if (checked.bookId != book['book_id'] ||
        checked.packageId != book['package_id'] ||
        checked.data['book']['gloss_language'] != package['gloss_language']) {
      throw StateError('Frozen package content mismatch');
    }
  }
}

void _validateContentDatabase(Database db, Database identity, Map manifest) {
  assertIsolatedApplicationConnection(db);
  final input = manifest['input'] as Map;
  final meta = db.select('SELECT * FROM v2_shadow_content_meta');
  final registry = db.select('SELECT * FROM v2_content_meta');
  if (meta.length != 1 ||
      meta.single['id'] != 1 ||
      meta.single['version'] != 1 ||
      meta.single['rules'] != _contentRules ||
      meta.single['input_sha'] != input['fingerprint'] ||
      meta.single['mapping_sha'] != (manifest['identity'] as Map)['sha256'] ||
      db.select('PRAGMA user_version').single.values.single !=
          input['user_version'] ||
      db.select('PRAGMA application_id').single.values.single !=
          input['application_id'] ||
      db.select('PRAGMA integrity_check').single.values.single != 'ok' ||
      db.select('PRAGMA foreign_key_check').isNotEmpty ||
      registry.length != 1 ||
      registry.single['version'] != 1 ||
      !p.equals(
        registry.single['root'] as String,
        p.join(manifest['directory'] as String, 'content'),
      ) ||
      db.select('SELECT 1 FROM v2_content_packages LIMIT 1').isNotEmpty ||
      db.select('SELECT 1 FROM v2_active_content LIMIT 1').isNotEmpty ||
      jsonEncode(_contentSchema(db)) != jsonEncode(manifest['schema'])) {
    throw StateError(
      'Content staging database schema, registry or metadata mismatch',
    );
  }
  final expected = input['tables'] as Map;
  if (jsonEncode(
        auditLexiconShadowTablesV2(db, expected.keys.cast<String>()),
      ) !=
      jsonEncode(expected)) {
    throw StateError('Legacy application data changed during content staging');
  }
  _validateContentRows(db, identity);
}

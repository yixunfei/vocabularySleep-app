part of 'lexicon_legacy_rollback_v2.dart';

Future<Map<String, Object?>> _rollbackDependencies(
  LexiconApplicationCheckpointV2 current,
  String staging,
) async {
  final meta = current.db.select('SELECT * FROM v2_content_meta');
  if (meta.length != 1 || meta.single['version'] != 1) {
    throw StateError('Rollback registry version');
  }
  final sourceRoot = meta.single['root'] as String;
  if (!p.equals(
    sourceRoot,
    await Directory(sourceRoot).resolveSymbolicLinks(),
  )) {
    throw StateError('Rollback registry root boundary');
  }
  final packages = current.db.select(
    'SELECT book_id,package_id FROM v2_content_packages ORDER BY book_id,package_id',
  );
  final content = p.join(staging, 'content');
  await Directory(content).create();
  for (final package in packages) {
    final source = _rollbackPackagePath(sourceRoot, package);
    final manifest = await _verifyRollbackPackage(source, package);
    final target = _rollbackPackagePath(content, package);
    await Directory(target).create(recursive: true);
    await File(
      p.join(target, 'manifest.json'),
    ).writeAsString(manifest.json, flush: true);
    for (final payload in manifest.files) {
      final path = p.join(source, payload['path'] as String);
      await requireLexiconCheckpointFileV2(path);
      final copy = File(p.join(target, payload['path'] as String));
      await copy.parent.create(recursive: true);
      await File(path).copy(copy.path);
    }
    await _verifyRollbackPackage(target, package);
  }
  final media = await copyLexiconFrozenMediaV2(
    current.path,
    sourceRoot,
    content,
  );
  return {
    'packages': packages.map((r) => Map<String, Object?>.from(r)).toList(),
    'media_files': media,
    'media': lexiconFrozenMediaInventoryV2(
      current.db,
    ).map((r) => Map<String, Object?>.from(r)).toList(),
  };
}

String _rollbackPackagePath(String root, Map row) {
  LexiconPackageManifestV2.identity(row['book_id']);
  if (row['package_id'] is! String ||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(row['package_id'] as String)) {
    throw StateError('Rollback package digest');
  }
  return p.join(
    root,
    'versions',
    row['book_id'] as String,
    row['package_id'] as String,
  );
}

Future<LexiconPackageManifestV2> _verifyRollbackPackage(
  String directory,
  Map row,
) async {
  if (!p.equals(directory, await Directory(directory).resolveSymbolicLinks())) {
    throw StateError('Rollback package directory boundary');
  }
  final manifest = await LexiconPackageVerifierV2.verify(directory);
  if (manifest.packageId != row['package_id'] ||
      manifest.bookId != row['book_id']) {
    throw StateError('Rollback package identity mismatch');
  }
  return manifest;
}

Future<void> _verifyRollbackDependencies(
  LexiconApplicationCheckpointV2 current,
  String staging,
  Map inventory,
) async {
  final sourceRoot =
      current.db.select('SELECT root FROM v2_content_meta').single['root']
          as String;
  for (final row in (inventory['packages'] as List).cast<Map>()) {
    await _verifyRollbackPackage(_rollbackPackagePath(sourceRoot, row), row);
    await _verifyRollbackPackage(
      _rollbackPackagePath(p.join(staging, 'content'), row),
      row,
    );
  }
  await LexiconFrozenMediaV2.open(current.db, sourceRoot);
  await LexiconFrozenMediaV2.open(current.db, p.join(staging, 'content'));
  await verifyLexiconCheckpointFileV2(
    p.join(staging, 'practice.sqlite'),
    (inventory['practice'] as Map)['file'] as Map,
  );
}

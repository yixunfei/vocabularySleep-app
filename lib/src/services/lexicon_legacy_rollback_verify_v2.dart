part of 'lexicon_legacy_rollback_v2.dart';

/// Verify the sealed candidate before its first runtime open. Its two archives
/// are exact checkpoints; their original root pointers are not silently edited.
/// No original source database or source content directory is required here.
Future<LexiconLegacyRollbackV2> verifyLexiconLegacyRollbackV2(
  String directory,
) => Isolate.run(() => _verifyLegacyRollback(directory));

Future<LexiconLegacyRollbackV2> _verifyLegacyRollback(String directory) async {
  final root = await Directory(directory).resolveSymbolicLinks();
  final manifestPath = await requireLexiconCheckpointFileV2(
    p.join(root, 'rollback.json'),
  );
  if (await File(manifestPath).length() > 8 * 1024 * 1024) {
    throw StateError('Rollback manifest limit');
  }
  final manifest = jsonDecode(await File(manifestPath).readAsString()) as Map;
  if (manifest['format'] != 'lexicon.legacy-rollback.v4' ||
      manifest['switch_allowed'] != false ||
      manifest['redistribution_allowed'] != false) {
    throw StateError('Unsupported rollback artifact');
  }
  final opened = <LexiconApplicationCheckpointV2>[];
  try {
    for (final pair in [
      ('legacy.sqlite', 'legacy_checkpoint'),
      ('canonical.sqlite', 'canonical_checkpoint'),
      ('application.sqlite', 'application'),
    ]) {
      final input = await LexiconApplicationCheckpointV2.open(
        p.join(root, pair.$1),
      );
      opened.add(input);
      if (jsonEncode(input.evidence) != jsonEncode(manifest[pair.$2])) {
        throw StateError('Rollback artifact checkpoint changed');
      }
    }
    final legacy = opened[0], current = opened[1], target = opened[2];
    auditLexiconShadowInputV2(legacy.db);
    final rows = _rollbackPreflight(legacy.db, current.db);
    assertCompletedLexiconAdoption(target.db);
    auditLexiconShadowInputV2(target.db);
    _verifyRollbackRelations(current.db, target.db);
    _verifyRollbackPracticeRelations(current.db, target.db);
    if (manifest['converted_words'] != rows.length ||
        jsonEncode(manifest['audit']) != jsonEncode(target.audit)) {
      throw StateError('Rollback artifact audit mismatch');
    }
    final packages = current.db
        .select(
          'SELECT book_id,package_id FROM v2_content_packages ORDER BY book_id,package_id',
        )
        .map((r) => Map<String, Object?>.from(r))
        .toList();
    final inventory = manifest['dependencies'] as Map;
    final media = lexiconFrozenMediaInventoryV2(
      current.db,
    ).map((r) => Map<String, Object?>.from(r)).toList();
    if (jsonEncode(inventory['packages']) != jsonEncode(packages) ||
        jsonEncode(inventory['media']) != jsonEncode(media) ||
        inventory['media_files'] != media.length ||
        manifest['canonical_archive_root'] !=
            current.db
                .select('SELECT root FROM v2_content_meta')
                .single['root']) {
      throw StateError('Rollback artifact dependency inventory mismatch');
    }
    for (final row in packages) {
      await _verifyRollbackPackage(
        _rollbackPackagePath(p.join(root, 'content'), row),
        row,
      );
    }
    final frozenMedia = await LexiconFrozenMediaV2.open(
      current.db,
      p.join(root, 'content'),
    );
    await _verifyFrozenRollbackPractice(
      current.db,
      root,
      inventory['practice'] as Map,
      frozenMedia,
    );
    for (final input in opened) {
      await input.verify();
    }
    return LexiconLegacyRollbackV2(root, rows.length);
  } finally {
    for (final input in opened.reversed) {
      input.close();
    }
  }
}

Future<void> _publishLegacyRollback({
  required Directory staging,
  required String destination,
  required LexiconApplicationCheckpointV2 legacy,
  required LexiconApplicationCheckpointV2 current,
  required Map<String, Object?> dependencies,
  required int count,
}) async {
  final target = p.join(staging.path, 'application.sqlite');
  final sealed = sqlite3.open(target, mode: OpenMode.readWrite);
  late Map<String, Object?> targetAudit;
  try {
    sealed.execute('PRAGMA journal_mode=DELETE; BEGIN');
    targetAudit = auditLexiconShadowInputV2(sealed);
    sealed.execute('ROLLBACK');
  } finally {
    sealed.dispose();
  }
  await File(p.join(staging.path, 'rollback.json')).writeAsString(
    jsonEncode({
      'format': 'lexicon.legacy-rollback.v4',
      'legacy_checkpoint': legacy.evidence,
      'canonical_checkpoint': current.evidence,
      'application': await lexiconCheckpointEvidenceV2(target),
      'audit': targetAudit,
      'converted_words': count,
      'dependencies': dependencies,
      'canonical_archive_root': current.db
          .select('SELECT root FROM v2_content_meta')
          .single['root'],
      'switch_allowed': false,
      'redistribution_allowed': false,
    }),
    flush: true,
  );
  if (!p.equals(staging.path, await staging.resolveSymbolicLinks()) ||
      await FileSystemEntity.type(destination, followLinks: false) !=
          FileSystemEntityType.notFound) {
    throw StateError('Rollback publication boundary');
  }
  await staging.rename(destination);
}

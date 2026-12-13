import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import '../models/lexicon_shadow_preparation_v2.dart';
import '../models/lexicon_shadow_mapping_v2.dart';
import '../models/lexicon_shadow_content_v2.dart';
import '../models/lexicon_shadow_adoption_v2.dart';
import '../models/lexicon_shadow_collection_origins_v2.dart';
import '../models/lexicon_entry_v2.dart';
import '../models/lexicon_overlay_v2.dart';
import '../models/lexicon_revision_v2.dart';
import '../models/lexicon_package_manifest_v2.dart';
import '../repositories/lexicon_content_repository_v2.dart';
import '../repositories/lexicon_user_store_v2.dart';
import 'lexicon_application_catalog_v2.dart';
import 'lexicon_word_projection_v2.dart';
import 'lexicon_package_installer_v2.dart';
import 'lexicon_legacy_conversion_v2.dart';
import 'lexicon_package_verifier_v2.dart';
import '../repositories/practice_writer_ownership.dart';
import '../repositories/practice_legacy_adoption_archive.dart';
import '../repositories/practice_legacy_recovery_reader.dart';
import 'database_service_native.dart';
import 'database_application_schema.dart';
import 'isolated_application_schema.dart' show applicationSchemaVersion;
import 'lexicon_shadow_audit_v2.dart';
import 'lexicon_frozen_media_v2.dart';
import 'lexicon_application_checkpoint_v2.dart';

part 'lexicon_shadow_preparation_validation_v2.dart';
part 'lexicon_shadow_mapping_v2.dart';
part 'lexicon_shadow_mapping_records_v2.dart';
part 'lexicon_shadow_mapping_claims_v2.dart';
part 'lexicon_shadow_content_v2.dart';
part 'lexicon_shadow_content_job_v2.dart';
part 'lexicon_shadow_content_validation_v2.dart';
part 'lexicon_shadow_content_rows_v2.dart';
part 'lexicon_shadow_adoption_v2.dart';
part 'lexicon_shadow_adoption_job_v2.dart';
part 'lexicon_shadow_adoption_validation_v2.dart';
part 'lexicon_shadow_adoption_selection_v2.dart';
part 'lexicon_shadow_adoption_rows_v2.dart';
part 'lexicon_shadow_adoption_batch_v2.dart';
part 'lexicon_shadow_adoption_write_scope_v2.dart';
part 'lexicon_shadow_adoption_practice_v2.dart';
part 'lexicon_shadow_media_v2.dart';
part 'lexicon_shadow_collection_origins_v2.dart';
part 'lexicon_shadow_collection_origin_rows_v2.dart';

const _shadowRules = 'legacy-full-copy.v1';
const _shadowManifestLimit = 4 * 1024 * 1024;

Future<LexiconShadowPreparationV2> runLexiconShadowPreparationV2({
  required String sourcePath,
  required String outputRoot,
}) => Isolate.run(
  () => prepareLexiconShadowV2(sourcePath: sourcePath, outputRoot: outputRoot),
);

/// Background entry for explicitly isolated legacy data only. The source
/// business DB is read-only; its existing practice ownership protocol is held.
Future<LexiconShadowPreparationV2> prepareLexiconShadowV2({
  required String sourcePath,
  required String outputRoot,
  Future<void> Function(String stage)? onStage,
}) async {
  final source = await _regularShadowFile(sourcePath);
  _probeShadowSource(source);
  final root = await Directory(outputRoot).resolveSymbolicLinks();
  final owner = PracticeWriterOwnership.acquire(source);
  try {
    // Validate SQLite at a longer path than the final published directory.
    final staging = await Directory(
      root,
    ).createTemp('.shadow-${const Uuid().v4().replaceAll('-', '')}-');
    final baselinePath = p.join(staging.path, 'baseline.sqlite');
    final shadowPath = p.join(staging.path, 'shadow.sqlite');
    final input = await _copyShadowBaseline(source, baselinePath);
    await onStage?.call('baseline_ready');
    final baseline = _auditShadowPath(baselinePath);
    _requireShadowFingerprint(input, baseline);
    await File(baselinePath).copy(shadowPath);
    await onStage?.call('shadow_ready');
    _requireShadowFingerprint(input, _auditShadowPath(shadowPath));
    final files = {
      'baseline.sqlite': await _shadowFileEvidence(baselinePath),
      'shadow.sqlite': await _shadowFileEvidence(shadowPath),
    };
    await onStage?.call('before_publish');
    await _verifyShadowFileEvidence(baselinePath, files['baseline.sqlite']!);
    await _verifyShadowFileEvidence(shadowPath, files['shadow.sqlite']!);
    _requireShadowFingerprint(input, _auditShadowPath(source));
    final manifest = {
      'format': 'lexicon.shadow-preparation.v1',
      'rules': _shadowRules,
      'phase': 'prepared',
      'source_path': source,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'input': input,
      'files': files,
      'switch_allowed': false,
      'redistribution_allowed': false,
    };
    final manifestBytes = utf8.encode(jsonEncode(manifest));
    if (manifestBytes.length > _shadowManifestLimit) {
      throw StateError('Shadow manifest size limit');
    }
    await File(
      p.join(staging.path, 'preparation.json'),
    ).writeAsBytes(manifestBytes, flush: true);
    final destination = p.join(
      root,
      's${const Uuid().v4().replaceAll('-', '')}',
    );
    if (await FileSystemEntity.type(destination, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError('Shadow preparation destination already exists');
    }
    await staging.rename(destination);
    return _shadowResult(destination, source, input);
  } finally {
    owner.close();
    // Failed private directories are retained for diagnosis, never recycled.
  }
}

Future<Map<String, Object?>> _copyShadowBaseline(
  String sourcePath,
  String targetPath,
) async {
  await File(targetPath).create(exclusive: true);
  final source = sqlite3.open(sourcePath, mode: OpenMode.readOnly);
  Database? target;
  try {
    target = sqlite3.open(targetPath, mode: OpenMode.readWrite);
    source.execute('PRAGMA busy_timeout=5000');
    source.execute('BEGIN');
    final input = auditLexiconShadowInputV2(source);
    // sqlite3_backup preserves implicit rowids; VACUUM can renumber them.
    await source.backup(target, nPage: -1).drain<void>();
    source.execute('COMMIT');
    target.execute('PRAGMA journal_mode=DELETE');
    return input;
  } finally {
    target?.dispose();
    source.dispose();
  }
}

/// Revalidates a prepared job without advancing migration or switching paths.
Future<LexiconShadowPreparationV2> reopenLexiconShadowPreparationV2(
  String directory,
) => Isolate.run(() => _reopenShadowPreparation(directory));

Future<LexiconShadowPreparationV2> _reopenShadowPreparation(
  String directory, {
  LexiconApplicationCheckpointV2? heldSource,
}) async {
  final root = Directory(directory).absolute.path;
  if (!p.equals(root, await Directory(root).resolveSymbolicLinks())) {
    throw StateError('Shadow preparation directory boundary');
  }
  final file = await _regularShadowFile(p.join(root, 'preparation.json'));
  if (await File(file).length() > _shadowManifestLimit) {
    throw StateError('Shadow manifest size limit');
  }
  final manifest = jsonDecode(await File(file).readAsString()) as Map;
  if (manifest['format'] != 'lexicon.shadow-preparation.v1' ||
      manifest['phase'] != 'prepared' ||
      manifest['rules'] != _shadowRules ||
      manifest['switch_allowed'] != false ||
      manifest['redistribution_allowed'] != false) {
    throw StateError('Unsupported shadow preparation or rules');
  }
  final sourcePath = manifest['source_path'] as String;
  if (heldSource != null && !p.equals(heldSource.path, sourcePath)) {
    throw StateError('Shadow preparation belongs to another source');
  }
  final source = await _regularShadowFile(sourcePath);
  if (p.isWithin(root, source)) {
    throw StateError('Shadow baseline cannot replace its source');
  }
  PracticeWriterOwnership? owner;
  if (heldSource == null) {
    _probeShadowSource(source);
    owner = PracticeWriterOwnership.acquire(source);
  }
  try {
    final input = Map<String, Object?>.from(manifest['input'] as Map);
    final files = manifest['files'] as Map;
    if (files.length != 2 ||
        !files.containsKey('baseline.sqlite') ||
        !files.containsKey('shadow.sqlite')) {
      throw StateError('Invalid shadow file inventory');
    }
    for (final name in ['baseline.sqlite', 'shadow.sqlite']) {
      final path = await _regularShadowFile(p.join(root, name));
      await _verifyShadowFileEvidence(path, files[name] as Map);
      _requireShadowFingerprint(input, _auditShadowPath(path));
    }
    _requireShadowFingerprint(
      input,
      heldSource == null
          ? _auditShadowPath(source)
          : auditLexiconShadowInputV2(heldSource.db),
    );
    await heldSource?.verify();
    return _shadowResult(root, source, input);
  } finally {
    owner?.close();
  }
}

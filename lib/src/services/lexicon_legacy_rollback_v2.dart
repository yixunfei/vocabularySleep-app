import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import '../models/lexicon_legacy_rollback_v2.dart';
import '../models/lexicon_package_manifest_v2.dart';
import '../models/lexicon_practice_content_snapshot_v2.dart';
import '../models/lexicon_revision_v2.dart';
import '../models/word_field.dart';
import '../repositories/lexicon_content_repository_v2.dart';
import '../repositories/lexicon_user_store_v2.dart';
import '../repositories/practice_pinned_reader.dart';
import '../repositories/practice_legacy_adoption_archive.dart';
import '../repositories/practice_legacy_recovery_reader.dart';
import '../repositories/practice_task_outbox_reader.dart';
import '../repositories/rollback_practice_content_store_v2.dart';
import 'database_service_native.dart';
import 'lexicon_adopted_order_v2.dart';
import 'lexicon_application_checkpoint_v2.dart';
import 'lexicon_frozen_media_v2.dart';
import 'lexicon_legacy_materialization_v2.dart';
import 'lexicon_legacy_write_guard_v2.dart';
import 'lexicon_package_media_v2.dart';
import 'lexicon_package_verifier_v2.dart';
import 'lexicon_shadow_audit_v2.dart';
import 'lexicon_word_projection_v2.dart';
import 'lexicon_rollback_practice_v2.dart';

part 'lexicon_legacy_rollback_schema_v2.dart';
part 'lexicon_legacy_rollback_dependencies_v2.dart';
part 'lexicon_legacy_rollback_restore_v2.dart';
part 'lexicon_legacy_rollback_verify_v2.dart';
part 'lexicon_legacy_rollback_identity_v2.dart';
part 'lexicon_legacy_rollback_relations_v2.dart';
part 'lexicon_legacy_rollback_practice_v2.dart';
part 'lexicon_legacy_rollback_sessions_v2.dart';

Future<LexiconLegacyRollbackV2> createLexiconLegacyRollbackV2({
  required String legacyCheckpointPath,
  required String currentCheckpointPath,
  required String outputRoot,
  required LexiconFieldLabelV2 fieldLabel,
}) => Isolate.run(
  () => createLexiconLegacyRollbackInWorkerV2(
    legacyCheckpointPath: legacyCheckpointPath,
    currentCheckpointPath: currentCheckpointPath,
    outputRoot: outputRoot,
    fieldLabel: fieldLabel,
  ),
);

/// Call only in a worker. The awaited callback is a fault/progress boundary;
/// failure leaves a private, non-runnable building candidate for diagnosis.
Future<LexiconLegacyRollbackV2> createLexiconLegacyRollbackInWorkerV2({
  required String legacyCheckpointPath,
  required String currentCheckpointPath,
  required String outputRoot,
  required LexiconFieldLabelV2 fieldLabel,
  Future<void> Function(int converted)? onWord,
}) async {
  final legacy = await LexiconApplicationCheckpointV2.open(
    legacyCheckpointPath,
  );
  LexiconApplicationCheckpointV2? current;
  AppDatabaseService? app;
  try {
    auditLexiconShadowInputV2(legacy.db);
    current = await LexiconApplicationCheckpointV2.open(currentCheckpointPath);
    final rows = _rollbackPreflight(legacy.db, current.db);
    final output = await Directory(outputRoot).resolveSymbolicLinks();
    final token = const Uuid().v4().replaceAll('-', '');
    final staging = await Directory(output).createTemp('.lr-$token-');
    final destination = p.join(output, 'lr-$token');
    final target = p.join(staging.path, 'application.sqlite');
    // Raw copies intentionally retain credentials and every unknown typed cell.
    await File(legacy.path).copy(p.join(staging.path, 'legacy.sqlite'));
    await File(current.path).copy(p.join(staging.path, 'canonical.sqlite'));
    await File(current.path).copy(target);
    await verifyLexiconCheckpointFileV2(target, current.evidence);
    app = await AppDatabaseService.openIsolated(target);
    final db = app.isolatedConnection;
    db.execute('BEGIN');
    try {
      if (jsonEncode(auditLexiconApplicationStateV2(db)) !=
          jsonEncode(current.audit)) {
        throw StateError('Native initialization changed rollback input');
      }
    } finally {
      db.execute('ROLLBACK');
    }
    db.execute(
      '''CREATE TABLE lexicon_rollback_meta(
      version INTEGER NOT NULL,phase TEXT NOT NULL,destination TEXT NOT NULL)''',
    );
    db.execute("INSERT INTO lexicon_rollback_meta VALUES(4,'building',?)", [
      p.join(destination, 'application.sqlite'),
    ]);
    final dependencies = await _rollbackDependencies(current, staging.path);
    final media = await LexiconFrozenMediaV2.open(
      current.db,
      p.join(staging.path, 'content'),
    );
    dependencies['practice'] = await _freezeRollbackPractice(
      current.db,
      staging.path,
      media,
    );
    _prepareLegacyRollback(legacy.db, current.db, db, rows, destination);
    final writeScope = await _materializeRollbackWords(
      app,
      rows,
      LexiconUserStoreV2(current.db),
      media,
      staging.path,
      destination,
      fieldLabel,
      onWord,
    );
    // Recheck all byte dependencies, not only the inputs used by projection.
    await _verifyRollbackDependencies(current, staging.path, dependencies);
    await legacy.verify();
    await current.verify();
    await verifyLexiconCheckpointFileV2(
      p.join(staging.path, 'legacy.sqlite'),
      legacy.evidence,
    );
    await verifyLexiconCheckpointFileV2(
      p.join(staging.path, 'canonical.sqlite'),
      current.evidence,
    );
    db.execute('BEGIN IMMEDIATE');
    try {
      final audit = auditLexiconShadowInputV2(db);
      writeScope?.verifyFinal(db, audit);
      _verifyRollbackPracticeRelations(current.db, db);
      db.execute("UPDATE lexicon_rollback_meta SET phase='ready'");
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    app.dispose();
    app = null;
    await _publishLegacyRollback(
      staging: staging,
      destination: destination,
      legacy: legacy,
      current: current,
      dependencies: dependencies,
      count: rows.length,
    );
    return LexiconLegacyRollbackV2(destination, rows.length);
  } finally {
    app?.dispose();
    current?.close();
    legacy.close();
  }
}

Future<LexiconLegacyWriteScopeV2?> _materializeRollbackWords(
  AppDatabaseService app,
  List<Row> rows,
  LexiconUserStoreV2 users,
  LexiconFrozenMediaV2? media,
  String staging,
  String destination,
  LexiconFieldLabelV2 fieldLabel,
  Future<void> Function(int)? onWord,
) async {
  final content = p.join(staging, 'content');
  final scope = onWord == null && rows.isNotEmpty
      ? app.prepareLegacyMaterializationScope()
      : null;
  LexiconContentRepositoryV2? repository;
  LexiconPackageMediaV2? packageMedia;
  (String, String)? currentPackage;
  void closePackage() {
    final opened = repository;
    repository = null;
    packageMedia = null;
    currentPackage = null;
    opened?.dispose();
  }

  try {
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final package = (row['book_id'] as String, row['package_id'] as String);
      if (currentPackage != package) {
        closePackage();
        final directory = _rollbackPackagePath(content, row);
        final opened = await LexiconContentRepositoryV2.openPackage(directory);
        repository = opened;
        if (opened.hasPackageMedia) {
          packageMedia = await LexiconPackageMediaV2.open(
            directory,
            package.$2,
          );
        }
        currentPackage = package;
      }
      _materializeRollbackWord(
        app,
        row,
        users,
        _rollbackMediaResolver(packageMedia, media, package.$1),
        repository!,
        scope,
        staging,
        destination,
        fieldLabel,
      );
      if (onWord != null) {
        // Fault and progress callbacks run with the package closed.
        closePackage();
        await onWord(i + 1);
      }
    }
  } finally {
    closePackage();
  }
  return scope;
}

LexiconMediaResolverV2? _rollbackMediaResolver(
  LexiconPackageMediaV2? package,
  LexiconFrozenMediaV2? legacy,
  String bookId,
) {
  final fallback = legacy?.resolver(bookId, null);
  return package == null ? fallback : (ref) => package.resolve(ref, fallback);
}

void _materializeRollbackWord(
  AppDatabaseService app,
  Row row,
  LexiconUserStoreV2 users,
  LexiconMediaResolverV2? media,
  LexiconContentRepositoryV2 repo,
  LexiconLegacyWriteScopeV2? scope,
  String staging,
  String destination,
  LexiconFieldLabelV2 fieldLabel,
) {
  final binding = _rollbackBinding(row);
  repo.sourceReference(
    itemId: binding.bookItemId,
    entryId: binding.entryId,
    ordinal: binding.legacyWordId == null ? row['sort_index'] as int : null,
  );
  final upstream = repo.detail(
    binding.entryId,
    revision: row['revision'] as String,
  );
  if (upstream == null ||
      lexiconContentRevisionV2(upstream.data) != upstream.revision) {
    throw StateError('Missing or damaged exact rollback content');
  }
  final view = users.resolve(binding.studyId, upstream);
  if (view.resolution.conflicts.isNotEmpty) {
    throw StateError('Unresolved rollback overlay conflicts');
  }
  final materialized = materializeLexiconLegacyContentV2(
    content: view.resolution.entry,
    binding: binding,
    ordinal: row['sort_index'] as int,
    glossLanguage: row['gloss_language'] as String,
    fieldLabel: fieldLabel,
    resolveMedia: (reference) {
      final resolved = media?.call(reference);
      if (resolved == null) return null;
      return WordFieldMediaItem.fromJsonMap({
        ...resolved.toJsonMap(),
        'source': p.join(
          destination,
          p.relative(resolved.source, from: staging),
        ),
      });
    },
  );
  final db = app.isolatedConnection;
  db.execute('BEGIN');
  late String digest;
  try {
    digest = archiveShadowLegacyWordV2(db, binding.localId, (_) {});
  } finally {
    db.execute('ROLLBACK');
  }
  app.writeLegacyMaterialization(
    wordbookId: row['wordbook_id'] as int,
    expectedLegacySha256: digest,
    materialized: materialized,
    scope: scope,
  );
}

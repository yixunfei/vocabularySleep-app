import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import '../models/lexicon_application_backup_v2.dart';
import '../models/lexicon_restore_preview_v2.dart';
import '../models/lexicon_package_manifest_v2.dart';
import '../utils/play_config_api_key_persistence.dart';
import 'background_safety_snapshot.dart';
import 'database_service_native.dart';
import 'lexicon_adopted_order_v2.dart';
import 'lexicon_package_verifier_v2.dart';
import 'lexicon_reference_layout_v2.dart';
import 'lexicon_frozen_media_v2.dart';
import 'learning/reading_archive.dart';

part 'lexicon_application_backup_validation_v2.dart';
part 'lexicon_application_backup_references_v2.dart';

typedef _RestoredPayloads = ({
  List<Map<String, String>> packages,
  List<(String, int)> media,
});

// Each key is a preview produced by the full verifier in this process. Rehash
// its files against those exact identities before publishing the selection.
final _verifiedRestores = Expando<_RestoredPayloads>();

Future<LexiconRestorePreviewV2> inspectLexiconRestoredApplicationV2(
  String directory,
  int expectedGeneration,
) => Isolate.run(() async {
  final root = await Directory(directory).resolveSymbolicLinks();
  final database = p.join(root, 'application.sqlite');
  await LexiconPackageManifestV2.requireFile(database);
  if (await _hasDatabaseSidecars(database)) {
    throw StateError('Unsealed restored database');
  }
  final inventory = _backupDatabase(database);
  final contentRoot = p.join(root, 'content');
  if (!p.equals(inventory.$1, contentRoot)) {
    throw StateError('Restored root mismatch');
  }
  final db = sqlite3.open(database, mode: OpenMode.readOnly);
  try {
    _verifyBackupWordOwnership(db);
    final readings = ReadingArchive.snapshot(db).length;
    for (final package in inventory.$2) {
      final source = await _verifyBackupPackage(contentRoot, package);
      _verifyBackupReferences(database, source, package);
    }
    await LexiconFrozenMediaV2.open(db, contentRoot);
    final counts = _restoreCounts(db);
    return LexiconRestorePreviewV2(
      directory: root,
      databaseSha256: await _backupDigest(database),
      expectedGeneration: expectedGeneration,
      books: counts.books,
      words: counts.words,
      packages: inventory.$2.length,
      readings: readings,
    );
  } finally {
    db.dispose();
  }
});

Future<LexiconApplicationBackupV2> createLexiconApplicationBackupV2({
  required String databasePath,
  required String contentRoot,
  required String outputRoot,
}) => Isolate.run(
  () => createLexiconApplicationBackupInWorkerV2(
    databasePath: databasePath,
    contentRoot: contentRoot,
    outputRoot: outputRoot,
  ),
);

/// Worker entry with an awaited snapshot boundary for progress/backpressure.
/// Later source writes cannot alter this snapshot's retained-package inventory.
Future<LexiconApplicationBackupV2> createLexiconApplicationBackupInWorkerV2({
  required String databasePath,
  required String contentRoot,
  required String outputRoot,
  Future<void> Function()? onSnapshot,
}) async {
  await LexiconPackageManifestV2.requireFile(databasePath);
  final sourceRoot = await Directory(contentRoot).resolveSymbolicLinks();
  final preflight = _backupDatabase(databasePath, sealed: false);
  if (!p.equals(preflight.$1, sourceRoot)) {
    throw StateError('Backup content root mismatch');
  }
  final output = await Directory(outputRoot).resolveSymbolicLinks();
  final token = const Uuid().v4().replaceAll('-', '');
  // The final name is shorter than staging: successful SQLite verification
  // must not become unreadable after rename on Windows path-length limits.
  final staging = await Directory(output).createTemp('.b-$token-');
  // Reuse the existing WAL-aware snapshot and credential-sanitization policy.
  // Incomplete private directories are retained; no broad cleanup is performed.
  final snapshot = await createBackgroundSafetySnapshot(
    sourcePath: databasePath,
    backupDirectory: staging.path,
    fileStem: 'application',
  );
  final database = await File(
    snapshot,
  ).rename(p.join(staging.path, 'application.sqlite'));
  final inventory = _backupDatabase(database.path);
  if (!p.equals(inventory.$1, sourceRoot)) {
    throw StateError('Snapshot content root changed');
  }
  await onSnapshot?.call();
  await _copyBackupPackages(
    sourceRoot,
    p.join(staging.path, 'content'),
    inventory.$2,
  );
  final mediaFiles = await copyLexiconFrozenMediaV2(
    database.path,
    sourceRoot,
    p.join(staging.path, 'content'),
  );
  final digest = await _backupDigest(database.path);
  await File(p.join(staging.path, 'manifest.json')).writeAsString(
    jsonEncode({
      // Older readers must reject backups whose registered media they cannot
      // copy. Media-free v1 artifacts retain their existing supported contract.
      'format': _backupContainsLocalMedia(database.path)
          ? 'lexicon.application-backup.v3'
          : mediaFiles == 0
          ? 'lexicon.application-backup.v1'
          : 'lexicon.application-backup.v2',
      'release_allowed': false,
      'database': {
        'path': 'application.sqlite',
        'bytes': await database.length(),
        'sha256': digest,
      },
      'packages': inventory.$2,
      'excluded': _backupExclusions,
    }),
    flush: true,
  );
  await verifyLexiconApplicationBackupV2(staging.path);
  final destination = p.join(output, 'b-$token.lxb');
  await _publishBackupDirectory(staging, destination);
  return LexiconApplicationBackupV2(
    directory: destination,
    packageCount: inventory.$2.length,
    databaseSha256: digest,
  );
}

Future<LexiconRestoredApplicationV2> restoreLexiconApplicationBackupV2({
  required String backupDirectory,
  required String outputRoot,
}) => Isolate.run(
  () async =>
      (await _restoreApplicationBackup(backupDirectory, outputRoot)).restored,
);

Future<LexiconRestorePreviewV2> prepareLexiconApplicationRestoreV2({
  required String backupDirectory,
  required String outputRoot,
  required int expectedGeneration,
  String? currentDatabasePath,
  String? sessionToken,
}) async {
  final result = await Isolate.run(
    () => _restoreApplicationBackup(
      backupDirectory,
      outputRoot,
      expectedGeneration: expectedGeneration,
      currentDatabasePath: currentDatabasePath,
      sessionToken: sessionToken,
    ),
  );
  final preview = result.preview!;
  _verifiedRestores[preview] = result.payloads!;
  return preview;
}

Future<void> recheckLexiconRestorePreviewV2(
  LexiconRestorePreviewV2 preview,
) async {
  final payloads = _verifiedRestores[preview];
  if (payloads == null) {
    final checked = await inspectLexiconRestoredApplicationV2(
      preview.directory,
      preview.expectedGeneration,
    );
    if (checked.databaseSha256 != preview.databaseSha256) {
      throw StateError('Restore preview changed');
    }
    return;
  }
  await Isolate.run(() async {
    final contentRoot = p.join(preview.directory, 'content');
    for (final package in payloads.packages) {
      await _verifyBackupPackage(contentRoot, package, recheckBytes: true);
    }
    for (final (digest, bytes) in payloads.media) {
      await verifyLexiconFrozenMediaFileV2(
        lexiconFrozenMediaPathV2(contentRoot, digest),
        digest,
        bytes,
      );
    }
    final database = p.join(preview.directory, 'application.sqlite');
    await LexiconPackageManifestV2.requireFile(database);
    if (await _hasDatabaseSidecars(database) ||
        await _backupDigest(database) != preview.databaseSha256) {
      throw StateError('Restore preview changed');
    }
  });
}

Future<
  ({
    LexiconRestoredApplicationV2 restored,
    LexiconRestorePreviewV2? preview,
    _RestoredPayloads? payloads,
  })
>
_restoreApplicationBackup(
  String backupDirectory,
  String outputRoot, {
  int? expectedGeneration,
  String? currentDatabasePath,
  String? sessionToken,
}) async {
  final (:backup, :databaseBytes, :packages) = await _verifyApplicationBackup(
    backupDirectory,
  );
  final output = await Directory(outputRoot).resolveSymbolicLinks();
  if (sessionToken != null &&
      !RegExp(r'^[0-9a-f]{32}$').hasMatch(sessionToken)) {
    throw ArgumentError.value(sessionToken, 'sessionToken');
  }
  final token = sessionToken ?? const Uuid().v4().replaceAll('-', '');
  final staging = sessionToken == null
      ? await Directory(output).createTemp('.r-$token-')
      : await Directory(p.join(output, '.review-$token.stage')).create();
  final destination = p.join(output, 'r-$token');
  final restoredContent = p.join(destination, 'content');
  final stagedContent = p.join(staging.path, 'content');
  final copied = await File(
    backup.databasePath,
  ).copy(p.join(staging.path, 'application.sqlite'));
  // The portable source can change after verification. Check the staged bytes
  // before using any of its media registrations.
  if (await copied.length() != databaseBytes ||
      await _backupDigest(copied.path) != backup.databaseSha256) {
    throw const FormatException('Backup changed during restore');
  }
  await _copyBackupPackages(backup.contentRoot, stagedContent, packages);
  for (final package in packages) {
    await _verifyBackupPackage(stagedContent, package, recheckBytes: true);
  }
  await copyLexiconFrozenMediaV2(
    copied.path,
    backup.contentRoot,
    stagedContent,
  );
  final db = sqlite3.open(copied.path, mode: OpenMode.readWrite);
  late final ({int books, int words})? counts;
  late final _RestoredPayloads? payloads;
  String? currentReadingDigest;
  late final int readings;
  try {
    db.execute('PRAGMA trusted_schema=OFF');
    db.execute('BEGIN IMMEDIATE');
    _rewriteRestoreRoot(db, restoredContent);
    db.execute('COMMIT');
    if (currentDatabasePath == null) {
      readings = ReadingArchive.snapshot(db).length;
    } else {
      final current = sqlite3.open(
        currentDatabasePath,
        mode: OpenMode.readOnly,
      );
      try {
        final merged = ReadingArchive.mergeRestoredDatabase(db, current);
        readings = merged.readings;
        currentReadingDigest = merged.sourceDigest;
      } finally {
        current.dispose();
      }
    }
    counts = expectedGeneration == null ? null : _restoreCounts(db);
    payloads = expectedGeneration == null
        ? null
        : (
            packages: packages,
            media: [
              for (final row in lexiconFrozenMediaInventoryV2(db))
                (row['sha256'] as String, row['bytes'] as int),
            ],
          );
  } finally {
    db.dispose();
  }
  final (contentRoot, restoredPackages) = _backupDatabase(copied.path);
  if (contentRoot != restoredContent ||
      jsonEncode(restoredPackages) != jsonEncode(packages)) {
    throw const FormatException('Restore inventory changed');
  }
  final databaseSha256 = await _backupDigest(copied.path);
  await File(p.join(staging.path, 'restored_from.json')).writeAsString(
    jsonEncode({
      'format': 'lexicon.application-restore.v1',
      'source_database_sha256': backup.databaseSha256,
      'restored_database_sha256': databaseSha256,
      'packages': packages,
    }),
    flush: true,
  );
  await _publishBackupDirectory(staging, destination);
  // Source references were checked against the verified packages, and the
  // copied database matched its digest before the content root was rewritten.
  // Confirmation independently rehashes the published candidate.
  return (
    restored: LexiconRestoredApplicationV2(destination),
    payloads: payloads,
    preview: expectedGeneration == null
        ? null
        : LexiconRestorePreviewV2(
            directory: destination,
            databaseSha256: databaseSha256,
            expectedGeneration: expectedGeneration,
            books: counts!.books,
            words: counts.words,
            packages: packages.length,
            readings: readings,
            currentReadingDigest: currentReadingDigest,
          ),
  );
}

({int books, int words}) _restoreCounts(Database db) => (
  books: db.select('SELECT count(*) AS n FROM wordbooks').single['n'] as int,
  words: db.select('SELECT count(*) AS n FROM words').single['n'] as int,
);

void _rewriteRestoreRoot(Database db, String contentRoot) {
  final tables = db.select("PRAGMA main.table_list('v2_content_meta')");
  if (tables.length != 1 ||
      tables.single['type'] != 'table' ||
      db.select('''
        SELECT 1 FROM main.sqlite_schema
        WHERE type='trigger' AND tbl_name='v2_content_meta' COLLATE NOCASE
      ''').isNotEmpty) {
    throw const FormatException('Unsafe restore content metadata');
  }
  db.execute('UPDATE main.v2_content_meta SET root=?', [contentRoot]);
  if (db.select('SELECT total_changes()').single.values.single != 1) {
    throw const FormatException('Restore content root changed other rows');
  }
}

Future<void> _publishBackupDirectory(
  Directory staging,
  String destination,
) async {
  if (!p.equals(await staging.resolveSymbolicLinks(), staging.path) ||
      !p.equals(p.dirname(staging.path), p.dirname(destination)) ||
      await FileSystemEntity.type(destination, followLinks: false) !=
          FileSystemEntityType.notFound) {
    throw StateError('Backup publication boundary');
  }
  await staging.rename(destination);
}

Future<void> _copyBackupPackages(
  String sourceRoot,
  String targetRoot,
  List<Map<String, String>> packages,
) async {
  await Directory(targetRoot).create();
  for (final package in packages) {
    final source = await _backupPackageDirectory(sourceRoot, package);
    final manifest = await LexiconPackageManifestV2.read(source);
    _checkBackupPackageIdentity(manifest, package);
    final target = p.join(
      targetRoot,
      'versions',
      package['book_id']!,
      package['package_id']!,
    );
    await Directory(target).create(recursive: true);
    await File(
      p.join(target, 'manifest.json'),
    ).writeAsString(manifest.json, flush: true);
    for (final payload in manifest.files) {
      final relative = payload['path'] as String;
      final original = File(p.join(source, relative));
      await LexiconPackageManifestV2.requireFile(original.path);
      if (!p.equals(await original.resolveSymbolicLinks(), original.path)) {
        throw const FormatException('Backup payload link boundary');
      }
      final copy = File(p.join(target, relative));
      await copy.parent.create(recursive: true);
      await original.copy(copy.path);
    }
  }
}

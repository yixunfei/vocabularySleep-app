part of 'lexicon_application_backup_v2.dart';

const _backupExclusions = [
  'secure_storage_and_play_config_api_keys',
  'external_media_and_cache',
  'uncommitted_memory',
  'unregistered_inactive_packages',
];

Future<String> _backupDigest(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

bool _backupContainsLocalMedia(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    return hasRegisteredLexiconLocalMediaV2(db);
  } finally {
    db.dispose();
  }
}

/// Validates a portable backup without opening or modifying any user database.
Future<LexiconApplicationBackupV2> verifyLexiconApplicationBackupV2(
  String directory,
) async => (await _verifyApplicationBackup(directory)).backup;

Future<
  ({
    LexiconApplicationBackupV2 backup,
    int databaseBytes,
    List<Map<String, String>> packages,
  })
>
_verifyApplicationBackup(String directory) async {
  final root = await Directory(directory).resolveSymbolicLinks();
  final manifestPath = p.join(root, 'manifest.json');
  await LexiconPackageManifestV2.requireFile(manifestPath);
  if (await File(manifestPath).length() > LexiconPackageManifestV2.rowLimit) {
    throw const FormatException('Backup manifest size limit');
  }
  final bytes = await File(manifestPath).readAsBytes();
  if (bytes.length > LexiconPackageManifestV2.rowLimit) {
    throw const FormatException('Backup manifest size limit');
  }
  final raw = jsonDecode(utf8.decode(bytes));
  LexiconPackageManifestV2.fields(raw, {
    'format',
    'release_allowed',
    'database',
    'packages',
    'excluded',
  });
  final data = raw as Map;
  if (!{
        'lexicon.application-backup.v1',
        'lexicon.application-backup.v2',
        'lexicon.application-backup.v3',
      }.contains(data['format']) ||
      data['release_allowed'] != false ||
      jsonEncode(data['excluded']) != jsonEncode(_backupExclusions)) {
    throw const FormatException('Unsupported backup contract');
  }
  LexiconPackageManifestV2.fields(data['database'], {
    'path',
    'bytes',
    'sha256',
  });
  final metadata = data['database'] as Map;
  if (metadata['path'] != 'application.sqlite' ||
      metadata['bytes'] is! int ||
      metadata['sha256'] is! String ||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(metadata['sha256'] as String)) {
    throw const FormatException('Invalid backup database metadata');
  }
  final databasePath = p.join(root, 'application.sqlite');
  await LexiconPackageManifestV2.requireFile(databasePath);
  for (final suffix in ['-wal', '-shm', '-journal']) {
    if (await FileSystemEntity.type(
          '$databasePath$suffix',
          followLinks: false,
        ) !=
        FileSystemEntityType.notFound) {
      throw const FormatException('Backup must be a standalone database');
    }
  }
  if (await File(databasePath).length() != metadata['bytes'] ||
      await _backupDigest(databasePath) != metadata['sha256']) {
    throw const FormatException('Backup database integrity mismatch');
  }
  final inventory = _backupDatabase(databasePath);
  if (jsonEncode(inventory.$2) != jsonEncode(data['packages'])) {
    throw const FormatException('Backup registered package inventory mismatch');
  }
  final contentRoot = p.join(root, 'content');
  final mediaDb = sqlite3.open(databasePath, mode: OpenMode.readOnly);
  try {
    _verifyBackupWordOwnership(mediaDb);
    if (data['format'] == 'lexicon.application-backup.v1' &&
        lexiconFrozenMediaInventoryV2(mediaDb).isNotEmpty) {
      throw const FormatException('Registered media requires backup v2');
    }
    if ((data['format'] == 'lexicon.application-backup.v3') !=
        hasRegisteredLexiconLocalMediaV2(mediaDb)) {
      throw const FormatException('Local media requires backup v3');
    }
    await LexiconFrozenMediaV2.open(mediaDb, contentRoot);
  } finally {
    mediaDb.dispose();
  }
  for (final package in inventory.$2) {
    final source = await _verifyBackupPackage(contentRoot, package);
    _verifyBackupReferences(databasePath, source, package);
  }
  return (
    backup: LexiconApplicationBackupV2(
      directory: root,
      packageCount: inventory.$2.length,
      databaseSha256: metadata['sha256'] as String,
    ),
    databaseBytes: metadata['bytes'] as int,
    packages: inventory.$2,
  );
}

Future<String> _verifyBackupPackage(
  String contentRoot,
  Map<String, String> package, {
  bool recheckBytes = false,
}) async {
  final directory = await _backupPackageDirectory(contentRoot, package);
  if (await _hasDatabaseSidecars(p.join(directory, 'content.sqlite'))) {
    throw const FormatException('Backup package must be a standalone database');
  }
  _checkBackupPackageIdentity(
    recheckBytes
        ? await LexiconPackageVerifierV2.verifyPayloads(directory)
        : await LexiconPackageVerifierV2.verify(directory),
    package,
  );
  return directory;
}

Future<bool> _hasDatabaseSidecars(String database) async {
  for (final suffix in ['-wal', '-shm', '-journal']) {
    if (await FileSystemEntity.type('$database$suffix', followLinks: false) !=
        FileSystemEntityType.notFound) {
      return true;
    }
  }
  return false;
}

(String, List<Map<String, String>>) _backupDatabase(
  String path, {
  bool sealed = true,
}) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    assertIsolatedApplicationConnection(db);
    db.execute('PRAGMA busy_timeout=5000');
    db.execute('BEGIN');
    for (final (table, versions) in [
      ('v2_content_meta', {1}),
      ('v2_app_catalog_meta', {2, lexiconProjectedReferenceCatalogVersion}),
      ('v2_practice_content_meta', {2}),
      ('v2_user_meta', {1}),
    ]) {
      final rows = db.select('SELECT version FROM $table');
      if (rows.length != 1 || !versions.contains(rows.single['version'])) {
        throw StateError('Unsupported backup schema: $table');
      }
      if (table == 'v2_app_catalog_meta') {
        verifyLexiconReferenceLayout(db, rows.single['version']);
      }
    }
    if (sealed &&
        db.select('PRAGMA journal_mode').single.values.single != 'delete') {
      throw StateError('Backup journal mode must be DELETE');
    }
    if (db.select('PRAGMA integrity_check').single.values.single != 'ok' ||
        db.select('PRAGMA foreign_key_check').isNotEmpty) {
      throw StateError('Backup application integrity');
    }
    final hasLease = db
        .select(
          "SELECT 1 FROM sqlite_master WHERE type='table' AND name='practice_writer_lease'",
        )
        .isNotEmpty;
    if (sealed &&
        hasLease &&
        db.select('SELECT 1 FROM practice_writer_lease LIMIT 1').isNotEmpty) {
      throw StateError('Backup contains active practice writer');
    }
    if (sealed) _checkBackupCredentialPolicy(db);
    if (db
        .select(
          'SELECT 1 FROM v2_app_books b LEFT JOIN v2_active_content a '
          'ON a.book_id=b.book_id WHERE a.book_id IS NULL OR a.package_id<>b.package_id '
          'OR a.generation<>b.generation LIMIT 1',
        )
        .isNotEmpty) {
      throw StateError('Backup active application binding mismatch');
    }
    final root =
        db.select('SELECT root FROM v2_content_meta').single['root'] as String;
    final count =
        db.select('SELECT count(*) AS n FROM v2_content_packages').single['n']
            as int;
    if (count > 10000) throw StateError('Backup package inventory limit');
    final packages = <Map<String, String>>[];
    for (final row in db.select(
      'SELECT book_id,package_id FROM v2_content_packages ORDER BY book_id,package_id',
    )) {
      LexiconPackageManifestV2.identity(row['book_id']);
      if (row['package_id'] is! String ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(row['package_id'] as String)) {
        throw const FormatException('Invalid backup package identity');
      }
      packages.add({
        'book_id': row['book_id'] as String,
        'package_id': row['package_id'] as String,
      });
    }
    return (root, packages);
  } finally {
    if (!db.autocommit) db.execute('ROLLBACK');
    db.dispose();
  }
}

void _checkBackupCredentialPolicy(Database db) {
  final rows = db.select('SELECT value FROM settings WHERE key=?', [
    playConfigSettingKey,
  ]);
  if (rows.isEmpty) return;
  final raw = rows.single['value'] as String?;
  if (raw == null || raw.trim().isEmpty) return;
  if (decodePlayConfigJson(raw) == null ||
      extractPlayConfigApiKeys(raw).values.any((value) => value != null)) {
    throw StateError('Backup contains unsanitized playConfig');
  }
}

Future<String> _backupPackageDirectory(
  String root,
  Map<String, String> package,
) async {
  final path = p.join(
    root,
    'versions',
    package['book_id']!,
    package['package_id']!,
  );
  if (!p.equals(await Directory(root).resolveSymbolicLinks(), root) ||
      !p.equals(await Directory(path).resolveSymbolicLinks(), path)) {
    throw const FormatException('Backup package directory boundary');
  }
  return path;
}

void _checkBackupPackageIdentity(
  LexiconPackageManifestV2 manifest,
  Map<String, String> package,
) {
  if (manifest.bookId != package['book_id'] ||
      manifest.packageId != package['package_id']) {
    throw const FormatException('Backup package identity mismatch');
  }
}

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import '../models/lexicon_package_manifest_v2.dart';
import '../repositories/lexicon_content_repository_v2.dart';
import 'lexicon_package_verifier_v2.dart';

class LexiconContentSelectionV2 {
  const LexiconContentSelectionV2({
    required this.bookId,
    required this.packageId,
    required this.generation,
    required this.directory,
  });
  final String bookId;
  final String packageId;
  final int generation;
  final String directory;

  /// A selected directory never changes when another version is activated.
  Future<LexiconContentRepositoryV2> open() async {
    final manifest = await LexiconPackageManifestV2.read(directory);
    if (manifest.bookId != bookId || manifest.packageId != packageId) {
      throw const FormatException('Selected package identity mismatch');
    }
    await LexiconPackageManifestV2.requireFile(
      p.join(directory, 'content.sqlite'),
    );
    return LexiconContentRepositoryV2.openPackage(directory);
  }
}

/// Prepared content is published but inactive. Only the installer can create it.
class LexiconPreparedPackageV2 {
  const LexiconPreparedPackageV2._(this._manifest, this._root);
  final LexiconPackageManifestV2 _manifest;
  final String _root;
  String get bookId => _manifest.bookId;
  String get packageId => _manifest.packageId;
  String get directory => p.join(_root, 'versions', bookId, packageId);
}

/// Caller supplies the isolated application database and isolated content root.
/// No cleanup, production path discovery, or user database migration occurs.
class LexiconPackageInstallerV2 {
  LexiconPackageInstallerV2._(this._db, this.root);
  final Database _db;
  final String root;

  static Future<LexiconPackageInstallerV2> open(
    Database database,
    String root,
  ) async {
    _requireConnection(database);
    await Directory(root).create(recursive: true);
    final resolved = await Directory(root).resolveSymbolicLinks();
    final installer = LexiconPackageInstallerV2._(database, resolved);
    await installer._directory(p.join(resolved, 'versions'));
    await installer._directory(p.join(resolved, '.pending'));
    installer._initialize();
    return installer;
  }

  static void _requireConnection(Database db) {
    if (!db.autocommit ||
        db.select('PRAGMA foreign_keys').single.values.single != 1) {
      throw StateError(
        'Installer requires idle isolated connection with foreign keys',
      );
    }
  }

  void _initialize() {
    _transaction(() {
      _db.execute(
        'CREATE TABLE IF NOT EXISTS v2_content_meta(version INTEGER NOT NULL,root TEXT NOT NULL)',
      );
      final rows = _db.select('SELECT * FROM v2_content_meta');
      if (rows.isEmpty) {
        _db.execute('INSERT INTO v2_content_meta VALUES (1,?)', [root]);
      } else if (rows.length != 1 ||
          rows.single['version'] != 1 ||
          !p.equals(rows.single['root'] as String, root)) {
        throw StateError('Content registry version or root mismatch');
      }
      _db.execute('''CREATE TABLE IF NOT EXISTS v2_content_packages(
        package_id TEXT PRIMARY KEY,book_id TEXT NOT NULL,
        UNIQUE(book_id,package_id))''');
      _db.execute(
        '''CREATE TABLE IF NOT EXISTS v2_active_content(
        book_id TEXT PRIMARY KEY,package_id TEXT NOT NULL,generation INTEGER NOT NULL,
        FOREIGN KEY(book_id,package_id) REFERENCES v2_content_packages(book_id,package_id))''',
      );
    });
  }

  LexiconContentSelectionV2? active(String bookId) {
    LexiconPackageManifestV2.identity(bookId);
    final rows = _db.select('SELECT * FROM v2_active_content WHERE book_id=?', [
      bookId,
    ]);
    if (rows.isEmpty) return null;
    final row = rows.single;
    return _selection(
      bookId,
      row['package_id'] as String,
      row['generation'] as int,
    );
  }

  /// Read a registered immutable version without changing the active pointer.
  LexiconContentSelectionV2 retained(String bookId, String packageId) {
    final selected = _selection(bookId, packageId, 0);
    if (_db.select(
      'SELECT 1 FROM v2_content_packages WHERE book_id=? AND package_id=?',
      [bookId, packageId],
    ).isEmpty) {
      throw StateError('Unknown retained content version');
    }
    return selected;
  }

  Future<LexiconContentSelectionV2> install(
    String source, {
    required int expectedGeneration,
  }) async {
    _requireConnection(_db);
    if (expectedGeneration < 0) {
      throw ArgumentError('Invalid activation generation');
    }
    return activatePrepared(
      await prepare(source),
      expectedGeneration: expectedGeneration,
    );
  }

  Future<LexiconPreparedPackageV2> prepare(
    String source, {
    String? expectedPackageId,
  }) async {
    _requireConnection(_db);
    final original = await LexiconPackageManifestV2.read(source);
    if (expectedPackageId != null && original.packageId != expectedPackageId) {
      throw const FormatException(
        'Package does not match the selected version',
      );
    }
    final pendingRoot = p.join(root, '.pending');
    await _directory(pendingRoot);
    final staging = await Directory(
      p.join(pendingRoot, const Uuid().v4()),
    ).create();
    // A failed copy/validation stays inactive and is retained for diagnosis.
    await File(
      p.join(staging.path, 'manifest.json'),
    ).writeAsString(original.json, flush: true);
    for (final info in original.files) {
      await _copyPayload(source, staging.path, info);
    }
    final checked = await LexiconPackageVerifierV2.verify(staging.path);
    if (checked.packageId != original.packageId) {
      throw const FormatException('Package manifest changed during staging');
    }
    final parent = p.join(root, 'versions', checked.bookId);
    await _directory(p.join(root, 'versions'));
    await _directory(parent);
    final target = p.join(parent, checked.packageId);
    var publishedHere = false;
    if (!await Directory(target).exists()) {
      try {
        await staging.rename(target);
        publishedHere = true;
      } on FileSystemException {
        // Another installer may have published this exact version first.
        if (!await Directory(target).exists()) rethrow;
      }
    }
    await _directory(target);
    // Successful rename publishes our already verified directory unchanged.
    // An existing directory (including a racing installation) is revalidated.
    final published = publishedHere
        ? checked
        : await LexiconPackageVerifierV2.verify(target);
    if (published.packageId != checked.packageId) {
      throw const FormatException('Published package identity mismatch');
    }
    return LexiconPreparedPackageV2._(published, root);
  }

  /// Revalidate exactly the published version reviewed by the user, without
  /// copying a mutable source again or requiring this version to be active.
  Future<LexiconPreparedPackageV2> preparePublished(
    String bookId,
    String packageId,
    String directory,
  ) async {
    _requireConnection(_db);
    final selected = _selection(bookId, packageId, 0);
    if (!p.equals(p.normalize(p.absolute(directory)), selected.directory)) {
      throw ArgumentError('Reviewed package directory mismatch');
    }
    if (await FileSystemEntity.type(selected.directory, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FormatException('Reviewed package directory unavailable');
    }
    final resolved = await Directory(selected.directory).resolveSymbolicLinks();
    if (!p.equals(resolved, selected.directory) ||
        !p.isWithin(root, resolved)) {
      throw const FormatException('Reviewed package escapes content root');
    }
    final manifest = await LexiconPackageVerifierV2.verify(selected.directory);
    if (manifest.bookId != bookId || manifest.packageId != packageId) {
      throw const FormatException('Reviewed package identity mismatch');
    }
    return LexiconPreparedPackageV2._(manifest, root);
  }

  /// [onActivate] is a synchronous participant in the same application commit.
  /// It must not perform asynchronous work or start an independent transaction.
  LexiconContentSelectionV2 activatePrepared(
    LexiconPreparedPackageV2 prepared, {
    required int expectedGeneration,
    void Function(LexiconContentSelectionV2 selection)? onActivate,
  }) {
    if (!p.equals(prepared._root, root) || expectedGeneration < 0) {
      throw ArgumentError('Prepared content root or generation mismatch');
    }
    return _activate(
      prepared._manifest,
      expectedGeneration,
      onActivate: onActivate,
    );
  }

  /// Re-selecting a retained package changes content only, never rolls back user data.
  Future<LexiconContentSelectionV2> selectRetained(
    String bookId,
    String packageId, {
    required int expectedGeneration,
  }) async {
    _requireConnection(_db);
    final selection = _selection(bookId, packageId, 0);
    if (_db.select(
      'SELECT 1 FROM v2_content_packages WHERE book_id=? AND package_id=?',
      [bookId, packageId],
    ).isEmpty) {
      throw StateError('Unknown retained content version');
    }
    await _directory(selection.directory);
    final manifest = await LexiconPackageVerifierV2.verify(selection.directory);
    if (manifest.bookId != bookId || manifest.packageId != packageId) {
      throw const FormatException('Retained package identity mismatch');
    }
    return _activate(manifest, expectedGeneration);
  }

  LexiconContentSelectionV2 _activate(
    LexiconPackageManifestV2 manifest,
    int expected, {
    void Function(LexiconContentSelectionV2 selection)? onActivate,
  }) => _transaction(() {
    if (onActivate == null &&
        _db
            .select(
              "SELECT 1 FROM sqlite_master WHERE type='table' AND name='v2_app_books'",
            )
            .isNotEmpty &&
        _db.select('SELECT 1 FROM v2_app_books WHERE book_id=?', [
          manifest.bookId,
        ]).isNotEmpty) {
      throw StateError('Application projection participant required');
    }
    final previous = active(manifest.bookId);
    if ((previous?.generation ?? 0) != expected) {
      throw StateError('Content activation generation conflict');
    }
    _db.execute('INSERT OR IGNORE INTO v2_content_packages VALUES (?,?)', [
      manifest.packageId,
      manifest.bookId,
    ]);
    _db.execute(
      '''INSERT INTO v2_active_content VALUES (?,?,?)
          ON CONFLICT(book_id) DO UPDATE SET package_id=excluded.package_id,generation=excluded.generation''',
      [manifest.bookId, manifest.packageId, expected + 1],
    );
    final selected = _selection(
      manifest.bookId,
      manifest.packageId,
      expected + 1,
    );
    onActivate?.call(selected);
    return selected;
  });

  LexiconContentSelectionV2 _selection(
    String bookId,
    String packageId,
    int generation,
  ) {
    LexiconPackageManifestV2.identity(bookId);
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(packageId)) {
      throw const FormatException('Invalid installed package identity');
    }
    return LexiconContentSelectionV2(
      bookId: bookId,
      packageId: packageId,
      generation: generation,
      directory: p.join(root, 'versions', bookId, packageId),
    );
  }

  static Future<void> _copyPayload(
    String source,
    String target,
    Map<String, Object?> info,
  ) async {
    final from = File(p.join(source, info['path']! as String));
    await LexiconPackageManifestV2.requireFile(from.path);
    if (info['kind'] == 'media' &&
        !p.equals(
          p.normalize(from.absolute.path),
          await from.resolveSymbolicLinks(),
        )) {
      throw const FormatException('Package media source link boundary');
    }
    final output = await File(
      p.join(target, info['path']! as String),
    ).open(mode: FileMode.write);
    var bytes = 0;
    try {
      await for (final chunk in from.openRead()) {
        bytes += chunk.length;
        if (bytes > (info['bytes']! as int)) {
          throw const FormatException('Source payload exceeded declared size');
        }
        await output.writeFrom(chunk);
      }
      if (bytes != info['bytes']) {
        throw const FormatException('Source payload truncated');
      }
      await output.flush();
    } finally {
      await output.close();
    }
  }

  Future<void> _directory(String path) async {
    await Directory(path).create();
    if (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FormatException(
        'Content storage directory must not be a link',
      );
    }
  }

  T _transaction<T>(T Function() action) {
    _requireConnection(_db);
    _db.execute('BEGIN IMMEDIATE');
    try {
      final result = action();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      if (!_db.autocommit) _db.execute('ROLLBACK');
      rethrow;
    }
  }
}

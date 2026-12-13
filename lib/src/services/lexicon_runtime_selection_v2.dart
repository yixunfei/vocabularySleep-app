import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import '../models/lexicon_restore_preview_v2.dart';
import '../models/lexicon_package_manifest_v2.dart';
import '../repositories/practice_writer_ownership.dart';
import 'app_log_service_native.dart';
import 'database_service_native.dart';
import 'lexicon_application_backup_v2.dart';
import 'lexicon_application_checkpoint_v2.dart';
import 'lexicon_legacy_rollback_v2.dart';
import 'lexicon_shadow_preparation_v2.dart';
import 'learning/reading_archive.dart';

part 'lexicon_runtime_rollback_rehearsal_v2.dart';
part 'lexicon_runtime_forward_rehearsal_v2.dart';
part 'lexicon_runtime_restore_reviews_v2.dart';

/// Restart selection for one explicitly isolated runtime. This ledger never
/// replaces an application DB, and keeps all prior selections for diagnosis.
class LexiconRuntimeSelectionV2 {
  LexiconRuntimeSelectionV2._(this.root);
  final String root;
  final _liveRestoreReviews = <String, Database>{};
  String get _path => p.join(root, 'lexicon-runtime.sqlite');
  String get restoreRoot => p.join(root, 'r');
  String get safetyRoot => p.join(root, 'b');

  static Future<LexiconRuntimeSelectionV2> open(
    String root, {
    required String initialDatabasePath,
    required String initialContentRoot,
    bool initialLegacyRehearsal = false,
  }) async {
    final resolved = await Directory(root).resolveSymbolicLinks();
    final runtime = LexiconRuntimeSelectionV2._(resolved);
    final exists = await FileSystemEntity.type(
      runtime._path,
      followLinks: false,
    );
    if (exists == FileSystemEntityType.notFound) {
      try {
        await File(runtime._path).create(exclusive: true);
      } on PathExistsException {
        // Another opener created the file. SQLite serializes initialization.
      }
    }
    final db = runtime._connectLedger();
    try {
      if (!_hasRuntimeTable(db, 'runtime_meta')) {
        await runtime._initializeLedger(
          db,
          initialDatabasePath,
          initialContentRoot,
          initialLegacyRehearsal,
        );
      }
      runtime._validateLedger(db);
    } finally {
      db.dispose();
    }
    await runtime._reclaimAbandonedRestoreReviews();
    return runtime;
  }

  Future<void> _initializeLedger(
    Database db,
    String initialDatabasePath,
    String initialContentRoot,
    bool legacy,
  ) async {
    final database = await _insideFile(initialDatabasePath);
    final content = await _insideDirectory(initialContentRoot);
    final probe = sqlite3.open(database, mode: OpenMode.readOnly);
    try {
      assertIsolatedApplicationConnection(probe);
      if (legacy) {
        await _insideFile(p.join(root, '.practice-process-test'));
        _assertLegacyRehearsal(probe);
      } else if (!p.equals(
        probe.select('SELECT root FROM v2_content_meta').single['root']
            as String,
        content,
      )) {
        throw StateError('Initial runtime content root mismatch');
      }
    } finally {
      probe.dispose();
    }
    db.execute('BEGIN IMMEDIATE');
    if (!_hasRuntimeTable(db, 'runtime_meta')) {
      _requireEmptyLedger(db);
      db.execute('''
        CREATE TABLE runtime_meta(version INTEGER NOT NULL,root TEXT NOT NULL);
        CREATE TABLE runtime_selections(generation INTEGER PRIMARY KEY,
          database_path TEXT NOT NULL,content_root TEXT NOT NULL,request_id TEXT UNIQUE,
          expected_generation INTEGER,database_sha256 TEXT);
      ''');
      db.execute('INSERT INTO runtime_meta VALUES (1,?)', [root]);
      db.execute(
        'INSERT INTO runtime_selections VALUES (1,?,?,NULL,NULL,NULL)',
        [p.relative(database, from: root), p.relative(content, from: root)],
      );
      if (legacy) {
        db.execute('''
          CREATE TABLE $_legacySelectionsTable(
            generation INTEGER PRIMARY KEY REFERENCES runtime_selections(generation)
            CHECK(generation=1));
          INSERT INTO $_legacySelectionsTable VALUES(1);
        ''');
      }
    }
    db.execute('COMMIT');
  }

  static void _requireEmptyLedger(Database db) {
    // A failed first transaction can leave a file with only an empty header.
    if (db.select('SELECT 1 FROM sqlite_master LIMIT 1').isNotEmpty ||
        (db.select('PRAGMA page_count').single.values.single as int) > 1 ||
        db.select('PRAGMA application_id').single.values.single != 0 ||
        db.select('PRAGMA user_version').single.values.single != 0) {
      throw StateError('Unsupported uninitialized runtime ledger');
    }
  }

  Database _connectLedger() {
    if (FileSystemEntity.typeSync(_path, followLinks: false) !=
            FileSystemEntityType.file ||
        !p.equals(File(_path).resolveSymbolicLinksSync(), _path)) {
      throw StateError('Runtime ledger boundary');
    }
    final db = sqlite3.open(_path, mode: OpenMode.readWrite);
    try {
      db.execute('PRAGMA busy_timeout=5000');
      return db;
    } catch (_) {
      db.dispose();
      rethrow;
    }
  }

  void _validateLedger(Database db) {
    final meta = db.select('SELECT * FROM runtime_meta');
    if (meta.length != 1 ||
        meta.single['version'] != 1 ||
        !p.equals(meta.single['root'] as String, root)) {
      throw StateError('Unsupported isolated runtime selection');
    }
  }

  Database _openLedger() {
    final db = _connectLedger();
    try {
      _validateLedger(db);
      return db;
    } catch (_) {
      db.dispose();
      rethrow;
    }
  }

  LexiconRuntimeLocationV2 get current {
    final db = _openLedger();
    try {
      return _currentLocation(db);
    } finally {
      db.dispose();
    }
  }

  LexiconRuntimeLocationV2 _currentLocation(Database db) {
    final row = db
        .select(
          'SELECT * FROM runtime_selections ORDER BY generation DESC LIMIT 1',
        )
        .single;
    final generation = row['generation'] as int;
    return LexiconRuntimeLocationV2(
      databasePath: _relativePath(row['database_path'] as String),
      contentRoot: _relativePath(row['content_root'] as String),
      generation: generation,
      isRollbackRehearsal: _rollbackSelection(db, generation) != null,
      isLegacyRehearsal: _legacyRehearsal(db, generation),
    );
  }

  Future<LexiconRuntimeLocationV2> openLocation() async {
    final db = _openLedger();
    late LexiconRuntimeLocationV2 location;
    late Row? rollback;
    late Row? forward;
    try {
      db.execute('BEGIN');
      location = _currentLocation(db);
      rollback = _rollbackSelection(db, location.generation);
      forward = _rehearsalReceipt(
        db,
        location.generation,
        _forwardSelectionsTable,
      );
    } finally {
      db.dispose();
    }
    await _insideFile(location.databasePath);
    await _insideDirectory(location.contentRoot);
    final probe = sqlite3.open(location.databasePath, mode: OpenMode.readOnly);
    try {
      assertIsolatedApplicationConnection(probe);
      assertCompletedLexiconAdoption(probe);
      if ((location.isLegacyRehearsal &&
              (rollback != null || forward != null)) ||
          (rollback != null && forward != null)) {
        throw StateError('Conflicting rehearsal selection modes');
      }
      if (rollback != null) {
        await _checkSelectedRollback(location, probe, rollback);
      } else if (location.isLegacyRehearsal) {
        await _insideFile(p.join(root, '.practice-process-test'));
        _assertLegacyRehearsal(probe);
      } else if (!p.equals(
        probe.select('SELECT root FROM v2_content_meta').single['root']
            as String,
        location.contentRoot,
      )) {
        throw StateError('Selected runtime root mismatch');
      }
      if (forward != null) {
        await _insideFile(p.join(root, '.practice-process-test'));
        final directory = p.dirname(location.databasePath);
        if (!p.equals(location.contentRoot, p.join(directory, 'content')) ||
            await _adoptionManifestSha(directory) !=
                forward['manifest_sha256']) {
          throw StateError('Selected adoption does not match its receipt');
        }
      }
    } finally {
      probe.dispose();
    }
    return location;
  }

  Future<LexiconRestorePreviewV2> prepare(
    String backupDirectory, {
    bool sessionBound = false,
  }) async {
    final location = current;
    if (location.isRollbackRehearsal || location.isLegacyRehearsal) {
      throw StateError('Portable restore cannot replace this rehearsal');
    }
    final generation = location.generation;
    await _createOwnedDirectory(restoreRoot);
    final token = sessionBound ? _beginRestoreReview() : null;
    try {
      return await prepareLexiconApplicationRestoreV2(
        backupDirectory: backupDirectory,
        outputRoot: restoreRoot,
        expectedGeneration: generation,
        currentDatabasePath: location.databasePath,
        sessionToken: token,
      );
    } catch (_) {
      if (token != null) await _releaseOwnedRestoreReview(token);
      rethrow;
    }
  }

  Future<void> ensureSafetyRoot() => _createOwnedDirectory(safetyRoot);

  Future<void> discardPreview(LexiconRestorePreviewV2 preview) async {
    final directory = p.normalize(p.absolute(preview.directory));
    final token = _restoreReviewToken(directory);
    if (token == null) {
      throw StateError('Unowned restore preview');
    }
    if (await _releaseOwnedRestoreReview(token)) return;
    final detached = _withRestoreReviewLedger((db) {
      if (FileSystemEntity.typeSync(
            _restoreReviewFile(token).path,
            followLinks: false,
          ) !=
          FileSystemEntityType.notFound) {
        return null;
      }
      return _detachRestoreCandidate(
        db,
        directory,
        p.join(restoreRoot, '.discarded-${const Uuid().v4()}'),
      );
    });
    await detached?.delete(recursive: true);
  }

  Future<int> confirm(
    LexiconRestorePreviewV2 preview,
    String requestId, {
    Future<void> Function()? beforeCommit,
  }) async {
    final generation = await _confirmRestore(preview, requestId, beforeCommit);
    if (_restoreReviewToken(preview.directory) case final token?) {
      await _releaseOwnedRestoreReview(token);
    }
    return generation;
  }

  Future<int> _confirmRestore(
    LexiconRestorePreviewV2 preview,
    String requestId,
    Future<void> Function()? beforeCommit,
  ) async {
    if (!Uuid.isValidUUID(fromString: requestId)) {
      throw ArgumentError('Invalid restore request');
    }
    final directory = await _insideDirectory(preview.directory);
    if (p.dirname(directory) != restoreRoot) {
      throw StateError('Unowned restore preview');
    }
    final database = p.join(directory, 'application.sqlite');
    final relative = p.relative(database, from: root);
    final prior = _receipt(requestId, relative, preview);
    if (prior != null) return prior;
    final selected = current;
    if (selected.isRollbackRehearsal || selected.isLegacyRehearsal) {
      throw StateError('Portable restore cannot replace this rehearsal');
    }
    if (selected.generation != preview.expectedGeneration) {
      throw StateError('Runtime selection changed');
    }
    await beforeCommit?.call();
    await _insideDirectory(directory);
    await recheckLexiconRestorePreviewV2(preview);
    if (preview.currentReadingDigest case final expected?) {
      final database = sqlite3.open(
        selected.databasePath,
        mode: OpenMode.readOnly,
      );
      try {
        if (ReadingArchive.restoreSourceDigest(database) != expected) {
          throw StateError('Reading library changed after restore preview');
        }
      } finally {
        database.dispose();
      }
    }
    final db = _openLedger();
    try {
      db.execute('BEGIN IMMEDIATE');
      final replay = _readReceipt(db, requestId, relative, preview);
      if (replay != null) {
        db.execute('COMMIT');
        return replay;
      }
      final location = _currentLocation(db);
      final generation = location.generation;
      if (generation != preview.expectedGeneration ||
          location.isRollbackRehearsal ||
          location.isLegacyRehearsal) {
        throw StateError('Runtime selection changed');
      }
      if (FileSystemEntity.typeSync(database, followLinks: false) !=
          FileSystemEntityType.file) {
        throw StateError('Restore preview was removed');
      }
      db.execute('INSERT INTO runtime_selections VALUES (?,?,?,?,?,?)', [
        generation + 1,
        relative,
        p.relative(p.join(directory, 'content'), from: root),
        requestId,
        generation,
        preview.databaseSha256,
      ]);
      db.execute('COMMIT');
      return generation + 1;
    } finally {
      if (!db.autocommit) db.execute('ROLLBACK');
      db.dispose();
    }
  }

  int? _receipt(String id, String relative, LexiconRestorePreviewV2 preview) {
    final db = _openLedger();
    try {
      return _readReceipt(db, id, relative, preview);
    } finally {
      db.dispose();
    }
  }

  int? _readReceipt(
    Database db,
    String id,
    String relative,
    LexiconRestorePreviewV2 preview,
  ) {
    final rows = db.select(
      'SELECT * FROM runtime_selections WHERE request_id=?',
      [id],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    if (row['database_path'] != relative ||
        row['expected_generation'] != preview.expectedGeneration ||
        row['database_sha256'] != preview.databaseSha256 ||
        _rollbackSelection(db, row['generation'] as int) != null ||
        _rehearsalReceipt(
              db,
              row['generation'] as int,
              _forwardSelectionsTable,
            ) !=
            null) {
      throw StateError('Restore request identity mismatch');
    }
    return row['generation'] as int;
  }

  String _relativePath(String relative) {
    if (p.isAbsolute(relative)) {
      throw StateError('Absolute runtime pointer');
    }
    final path = p.normalize(p.join(root, relative));
    if (!p.isWithin(root, path)) {
      throw StateError('Runtime pointer escapes root');
    }
    return path;
  }

  Future<String> _insideFile(String path) async {
    await LexiconPackageManifestV2.requireFile(path);
    final resolved = await File(path).resolveSymbolicLinks();
    if (!p.isWithin(root, resolved) ||
        !p.equals(resolved, p.normalize(p.absolute(path)))) {
      throw StateError('Runtime file boundary');
    }
    return resolved;
  }

  Future<String> _insideDirectory(String path) async {
    final resolved = await Directory(path).resolveSymbolicLinks();
    if (!p.isWithin(root, resolved) ||
        !p.equals(resolved, p.normalize(p.absolute(path)))) {
      throw StateError('Runtime directory boundary');
    }
    return resolved;
  }

  Future<void> _createOwnedDirectory(String path) async {
    await Directory(path).create();
    await _insideDirectory(path);
  }
}

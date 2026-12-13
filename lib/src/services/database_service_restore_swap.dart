part of 'database_service_native.dart';

extension AppDatabaseServiceRestoreSwap on AppDatabaseService {
  File get _pendingRestoreOriginal => File('$dbPath.restore_pending');

  Database _lockRestoreSwap() {
    // Use a stable SQLite lock even when a restore has moved the live DB.
    final lock = sqlite3.open('$dbPath.restore_lock');
    try {
      lock.execute('PRAGMA busy_timeout=0');
      lock.execute('BEGIN EXCLUSIVE');
      return lock;
    } catch (_) {
      lock.dispose();
      rethrow;
    }
  }

  void _openStartupDatabase({void Function()? beforeOpen}) {
    final lock = _lockRestoreSwap();
    try {
      final pending = _pendingRestoreOriginal;
      final type = FileSystemEntity.typeSync(pending.path, followLinks: false);
      if (type != FileSystemEntityType.notFound) {
        if (type != FileSystemEntityType.file) {
          throw StateError('Invalid original database for interrupted restore');
        }
        final original = sqlite3.open(pending.path, mode: OpenMode.readOnly);
        try {
          original.execute('PRAGMA trusted_schema=OFF');
          if (_isolationDirectory != null) {
            assertIsolatedApplicationConnection(original);
          }
          final checks = original.select('PRAGMA quick_check');
          if (checks.length != 1 || checks.single.values.single != 'ok') {
            throw StateError(
              'Original database failed interrupted restore check',
            );
          }
        } finally {
          original.dispose();
        }
        _restoreOriginalDatabase(pending);
      }
      beforeOpen?.call();
      _openDatabase();
    } finally {
      lock.dispose();
    }
  }

  Future<void> _installSafetySnapshot(File staged) async {
    final lock = _lockRestoreSwap();
    final pending = _pendingRestoreOriginal;
    var closedOriginal = false;
    var movedOriginal = false;
    var openedReplacement = false;
    try {
      if (FileSystemEntity.typeSync(pending.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw StateError('An interrupted restore is already pending');
      }
      final checkpoint = _db.select('PRAGMA wal_checkpoint(TRUNCATE)');
      if (checkpoint.first['busy'] != 0) {
        throw StateError('Cannot restore while database checkpoint is busy');
      }
      // Moving the database requires a self-contained file and exclusive access.
      final journal = _db.select('PRAGMA journal_mode=DELETE');
      if (journal.single.values.single != 'delete') {
        throw StateError('Cannot restore while the live database is in use');
      }
      _db.dispose();
      closedOriginal = true;
      File(dbPath).renameSync(pending.path);
      movedOriginal = true;
      _removeRestoreSidecars();
      staged.renameSync(dbPath);
      _openDatabase();
      openedReplacement = true;
      await _prepareDatabase();
      // The original remains recoverable until the replacement is ready.
      pending.deleteSync();
    } catch (_) {
      if (openedReplacement) _db.dispose();
      if (movedOriginal) _restoreOriginalDatabase(pending);
      if (closedOriginal) {
        _openDatabase();
        await _prepareDatabase();
      }
      rethrow;
    } finally {
      lock.dispose();
    }
  }

  void _restoreOriginalDatabase(File pending) {
    _removeRestoreSidecars();
    pending.renameSync(dbPath);
  }

  void _removeRestoreSidecars() {
    for (final suffix in ['-wal', '-shm', '-journal']) {
      final file = File('$dbPath$suffix');
      if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        file.deleteSync();
      }
    }
  }
}

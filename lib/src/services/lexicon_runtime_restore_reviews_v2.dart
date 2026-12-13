part of 'lexicon_runtime_selection_v2.dart';

final _restoreCandidateName = RegExp(r'^r-([0-9a-f]{32})$');
final _reviewLockName = RegExp(r'^\.review-([0-9a-f]{32})\.lock$');

extension LexiconRuntimeRestoreReviews on LexiconRuntimeSelectionV2 {
  String? _restoreReviewToken(String path) =>
      p.equals(p.dirname(path), restoreRoot)
      ? _restoreCandidateName.firstMatch(p.basename(path))?.group(1)
      : null;

  File _restoreReviewFile(String token) =>
      File(p.join(restoreRoot, '.review-$token.lock'));

  T _withRestoreReviewLedger<T>(T Function(Database) operation) {
    final db = _openLedger();
    try {
      db.execute('BEGIN IMMEDIATE');
      return operation(db);
    } finally {
      if (!db.autocommit) db.execute('ROLLBACK');
      db.dispose();
    }
  }

  String _beginRestoreReview() {
    final token = const Uuid().v4().replaceAll('-', '');
    _liveRestoreReviews[token] = _withRestoreReviewLedger((_) {
      final marker = _restoreReviewFile(token)..createSync(exclusive: true);
      return _tryRestoreReviewLock(marker) ??
          (throw StateError('Could not own the new restore review'));
    });
    return token;
  }

  Database? _tryRestoreReviewLock(File marker) {
    final type = FileSystemEntity.typeSync(marker.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file ||
        !p.equals(marker.resolveSymbolicLinksSync(), marker.path)) {
      throw StateError('Restore review lock boundary');
    }
    final lease = sqlite3.open(marker.path, mode: OpenMode.readWrite);
    try {
      lease.execute('PRAGMA busy_timeout=0');
      lease.execute('BEGIN EXCLUSIVE');
      return lease;
    } on SqliteException catch (error) {
      lease.dispose();
      if (error.resultCode == SqlError.SQLITE_BUSY ||
          error.resultCode == SqlError.SQLITE_LOCKED) {
        return null;
      }
      rethrow;
    } catch (_) {
      lease.dispose();
      rethrow;
    }
  }

  Future<void> _reclaimAbandonedRestoreReviews() async {
    final directory = Directory(restoreRoot);
    if (await FileSystemEntity.type(restoreRoot, followLinks: false) !=
        FileSystemEntityType.directory) {
      return;
    }
    try {
      await _insideDirectory(restoreRoot);
      await for (final entry in directory.list(followLinks: false)) {
        final token = _reviewLockName
            .firstMatch(p.basename(entry.path))
            ?.group(1);
        if (entry is! File || token == null) continue;
        try {
          final lease = _withRestoreReviewLedger(
            (_) => _tryRestoreReviewLock(entry),
          );
          if (lease != null) await _retireRestoreReview(token, lease);
        } catch (error, stack) {
          _logRestoreReviewCleanup(error, stack);
        }
      }
    } catch (error, stack) {
      _logRestoreReviewCleanup(error, stack);
    }
  }

  Future<bool> _releaseOwnedRestoreReview(String token) async {
    final lease = _liveRestoreReviews.remove(token);
    if (lease == null) return false;
    await _retireRestoreReview(token, lease);
    return true;
  }

  Future<void> _retireRestoreReview(String token, Database lease) async {
    final staged = p.join(restoreRoot, '.review-$token.stage');
    final detached = p.join(restoreRoot, '.review-$token.discarded');
    var closed = false;
    try {
      _withRestoreReviewLedger((db) {
        _detachRestoreCandidate(db, p.join(restoreRoot, 'r-$token'), detached);
      });
      await _ownedReviewDirectory(staged)?.delete(recursive: true);
      await _ownedReviewDirectory(detached)?.delete(recursive: true);
      _withRestoreReviewLedger((_) {
        closed = true;
        lease.dispose();
        _restoreReviewFile(token).deleteSync();
      });
    } catch (error, stack) {
      _logRestoreReviewCleanup(error, stack);
    } finally {
      if (!closed) lease.dispose();
    }
  }

  Directory? _detachRestoreCandidate(
    Database db,
    String directory,
    String detached,
  ) {
    final relative = p.relative(directory, from: root);
    if (db.select(
      'SELECT 1 FROM runtime_selections '
      'WHERE database_path=? OR content_root=? LIMIT 1',
      [p.join(relative, 'application.sqlite'), p.join(relative, 'content')],
    ).isNotEmpty) {
      return null;
    }
    final candidate = _ownedReviewDirectory(directory);
    if (candidate == null) return null;
    if (FileSystemEntity.typeSync(detached, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError('Restore review already has a detached directory');
    }
    // Move out of the published path while the selection ledger is locked.
    return candidate.renameSync(detached);
  }

  Directory? _ownedReviewDirectory(String path) {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    final directory = Directory(path);
    if (type != FileSystemEntityType.directory ||
        !p.equals(directory.resolveSymbolicLinksSync(), path)) {
      throw StateError('Runtime directory boundary');
    }
    return directory;
  }
}

void _logRestoreReviewCleanup(Object error, StackTrace stack) {
  AppLogService.instance.e(
    'lexicon',
    'Could not reclaim a portable restore review',
    error: error,
    stackTrace: stack,
  );
}

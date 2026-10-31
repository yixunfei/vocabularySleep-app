import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

/// OS-backed SQLite locks arbitrate connections as well as whole processes.
/// Never unlink this sidecar while the application can be running.
final class PracticeWriterOwnership {
  PracticeWriterOwnership._(this._lock);

  static const ownerPrefix = 'sqlite-mutex-v1:';
  static final _ownerPattern = RegExp(
    r'^sqlite-mutex-v1:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  final Database _lock;
  bool _closed = false;

  static PracticeWriterOwnership acquire(String databasePath) {
    final canonical = File(databasePath).resolveSymbolicLinksSync();
    final lock = sqlite3.open('$canonical.practice-owner.sqlite');
    try {
      lock.execute('PRAGMA busy_timeout=0');
      final mode = lock
          .select('PRAGMA journal_mode=DELETE')
          .single
          .values
          .single;
      if (mode != 'delete') {
        throw StateError('Invalid practice ownership lock mode');
      }
      lock.execute('BEGIN EXCLUSIVE');
      return PracticeWriterOwnership._(lock);
    } catch (_) {
      lock.dispose();
      rethrow;
    }
  }

  /// Only holders of this protocol's live mutex may write recoverable owners.
  static bool isRecoverableOwner(Object? value) =>
      value is String && _ownerPattern.hasMatch(value);

  /// The caller holds this mutex until recovery or worker termination finishes.
  void recoverOrphanedLease(Database database) {
    if (_closed) throw StateError('Practice ownership lock is closed');
    recoverGuardedPracticeLease(database);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    // Disposing rolls back the empty transaction and releases the OS lock.
    _lock.dispose();
  }
}

/// Caller must hold the path's mutex, possibly in the worker's parent isolate.
/// Runs in the worker so business-database contention cannot block the UI isolate.
void recoverGuardedPracticeLease(Database database) {
  database.execute('BEGIN IMMEDIATE');
  try {
    final tables = database.select(
      "SELECT 1 FROM sqlite_master WHERE type='table' AND name='practice_writer_lease'",
    );
    if (tables.isNotEmpty) {
      final rows = database.select(
        'SELECT id,owner,writing FROM practice_writer_lease',
      );
      if (rows.isNotEmpty) {
        final versions = database.select(
          'SELECT version FROM practice_ledger_version',
        );
        if (versions.length != 1 ||
            ![1, 2].contains(versions.single['version']) ||
            rows.length != 1 ||
            rows.single['id'] != 1 ||
            ![0, 1].contains(rows.single['writing']) ||
            !PracticeWriterOwnership.isRecoverableOwner(rows.single['owner'])) {
          throw StateError(
            'Unverified practice owner or ledger; explicit recovery required',
          );
        }
        database.execute(
          'DELETE FROM practice_writer_lease WHERE id=1 AND owner=?',
          [rows.single['owner']],
        );
      }
    }
    database.execute('COMMIT');
  } catch (_) {
    database.execute('ROLLBACK');
    rethrow;
  }
}

/// Runs before schema migration or any legacy projection write is enabled.
void recoverPracticeWriterOwnership(Database database, String path) {
  final exists = database.select(
    "SELECT 1 FROM sqlite_master WHERE type='table' AND name='practice_writer_lease'",
  );
  if (exists.isEmpty ||
      database.select('SELECT 1 FROM practice_writer_lease LIMIT 1').isEmpty) {
    return;
  }
  final ownership = PracticeWriterOwnership.acquire(path);
  try {
    ownership.recoverOrphanedLease(database);
  } finally {
    ownership.close();
  }
}

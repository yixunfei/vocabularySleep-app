import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../models/practice_content_index.dart';
import '../models/practice_session_limits.dart';

/// Disposable derived data, with file-backed SQLite temp storage and no full
/// Dart meaning array. This connection never opens the application database.
class PracticeMeaningSqlIndex implements PracticeMeaningPool {
  PracticeMeaningSqlIndex() : _db = sqlite3.openInMemory() {
    _db.execute('''
      PRAGMA temp_store=FILE;
      CREATE TEMP TABLE meanings(
        position INTEGER PRIMARY KEY,normalized TEXT NOT NULL UNIQUE,
        display TEXT NOT NULL);
    ''');
  }
  final Database _db;
  int _length = 0;
  bool _closed = false;

  void _requireOpen() {
    if (_closed) throw StateError('Practice meaning index closed');
  }

  @override
  int get length {
    _requireOpen();
    return _length;
  }

  /// Atomic bounded batches; normalized duplicates retain their first display.
  void append(List<String> meanings) {
    _requireOpen();
    if (meanings.length > 60 ||
        meanings.fold<int>(0, (n, s) => n + utf8.encode(s).length) >
            8 * 1024 * 1024) {
      throw ArgumentError('Oversized practice meaning batch');
    }
    var next = _length;
    _db.execute('BEGIN');
    final insert = _db.prepare('INSERT OR IGNORE INTO meanings VALUES (?,?,?)');
    try {
      for (final raw in meanings) {
        final display = raw.trim();
        final normalized = normalizePracticeText(display);
        if (normalized.isEmpty) continue;
        insert.execute([next, normalized, display]);
        next += _db.updatedRows;
        if (next > maxPracticeSessionWords) {
          throw StateError('Practice meaning index exceeds queue limit');
        }
      }
      _db.execute('COMMIT');
      _length = next;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    } finally {
      insert.dispose();
    }
  }

  @override
  int? indexOf(String normalized) {
    _requireOpen();
    final rows = _db.select(
      'SELECT position FROM meanings WHERE normalized=?',
      [normalized],
    );
    return rows.isEmpty ? null : rows.single['position'] as int;
  }

  @override
  String at(int index) {
    RangeError.checkValidIndex(index, this, 'index', length);
    return _db.select('SELECT display FROM meanings WHERE position=?', [
          index,
        ]).single['display']
        as String;
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    _db.dispose();
  }
}

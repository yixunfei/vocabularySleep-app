import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import '../models/lexicon_practice_content_snapshot_v2.dart';
import '../models/practice_session_limits.dart';
import '../models/word_entry.dart';
import '../services/database_service_native.dart';
import '../services/wordbook_scope_query.dart';

part 'rollback_practice_content_capture_v2.dart';
part 'rollback_practice_session_schema_v2.dart';

final rollbackPracticeCaptureTables = Set<String>.unmodifiable({
  ..._captureColumns.keys,
  ..._captureSessionColumns.keys,
});

/// Current legacy presentation, independent of historical package pins.
/// The caller owns the database and a transaction for the whole read operation.
class RollbackPracticeContentStoreV2 {
  RollbackPracticeContentStoreV2(this.db) {
    if (db.autocommit) throw StateError('Rollback content requires a snapshot');
    _requireRollback(db);
    final versions = db.select(
      'SELECT version FROM lexicon_rollback_capture_meta',
    );
    if (versions.length != 1 || versions.single['version'] != 1) {
      throw StateError('Unsupported rollback capture storage');
    }
  }
  final Database db;
  static const maxContentBytes = 4 * 1024 * 1024;

  void prepareSessions() => _prepareRollbackCaptureSessions(db);

  static void _requireRollback(Database db) {
    assertIsolatedApplicationConnection(db);
    assertCompletedLexiconAdoption(db);
    final rows = db.select('SELECT version,phase FROM lexicon_rollback_meta');
    if (rows.length != 1 ||
        rows.single['version'] != 4 ||
        rows.single['phase'] != 'ready') {
      throw StateError(
        'Fresh capture requires a published rollback application',
      );
    }
  }

  static LexiconPracticeContentSnapshotV2 captureInWorker(
    String path,
    int book,
    List<int> ids, {
    String? requestId,
    PracticeContentScopeV2 scope = PracticeContentScopeV2.wordbook,
  }) {
    if (ids.isEmpty ||
        ids.length > maxPracticeSessionWords ||
        ids.any((i) => i < 1)) {
      throw ArgumentError('Invalid rollback capture queue');
    }
    final snapshot = LexiconPracticeContentSnapshotV2.fromJson(
      LexiconPracticeContentSnapshotV2(
        requestId ?? const Uuid().v4(),
        book,
        ids.length,
        scope: scope,
      ).toJson(),
    );
    final db = sqlite3.open(path, mode: OpenMode.readWrite);
    try {
      db.execute('PRAGMA foreign_keys=ON');
      db.execute('PRAGMA busy_timeout=5000');
      db.execute('PRAGMA temp_store=FILE');
      db.execute('BEGIN IMMEDIATE');
      _requireRollback(db);
      _prepareRollbackCaptureSchema(db);
      RollbackPracticeContentStoreV2(db)._capture(path, snapshot, ids);
      db.execute('COMMIT');
      return snapshot;
    } catch (_) {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    } finally {
      db.dispose();
    }
  }

  LexiconPracticeContentSnapshotV2 snapshot(String id) {
    final rows = db.select(
      'SELECT wordbook_id,item_count,scope_kind FROM lexicon_rollback_capture_snapshots WHERE snapshot_id=?',
      [id],
    );
    if (rows.length != 1) throw StateError('Missing rollback capture snapshot');
    final row = rows.single;
    return LexiconPracticeContentSnapshotV2.fromJson({
      'id': id,
      'wordbookId': row['wordbook_id'],
      'length': row['item_count'],
      if (row['scope_kind'] != 'wordbook') 'scope': row['scope_kind'],
    });
  }

  List<WordEntry> page(String id, {required int offset, required int limit}) {
    if (offset < 0 || limit < 1 || limit > 60) {
      throw ArgumentError('Invalid rollback content page');
    }
    final meta = snapshot(id);
    return positions(
      id,
      List.generate((meta.length - offset).clamp(0, limit), (i) => offset + i),
    );
  }

  List<WordEntry> positions(String id, List<int> positions) {
    final meta = snapshot(id);
    if (positions.length > 60 ||
        positions.any((i) => i < 0 || i >= meta.length)) {
      throw ArgumentError('Invalid rollback content positions');
    }
    final result = <WordEntry>[];
    var bytes = 0;
    for (final index in positions) {
      final sizes = db.select(
        '''SELECT length(CAST(c.word_json AS BLOB)) AS bytes
        FROM lexicon_rollback_capture_items i JOIN lexicon_rollback_capture_contents c USING(content_sha256)
        WHERE i.snapshot_id=? AND i.question_index=?''',
        [id, index],
      );
      if (sizes.length != 1) {
        throw StateError('Missing rollback content position');
      }
      final size = sizes.single['bytes'] as int;
      if (size > maxContentBytes) {
        throw const FormatException('Oversized rollback word');
      }
      bytes += size;
      if (bytes > 8 * 1024 * 1024) {
        throw const PracticeContentPageLimitException();
      }
      final row = db
          .select(
            '''SELECT c.content_sha256,c.word_id,c.wordbook_id,c.entry_uid,c.word_json
        FROM lexicon_rollback_capture_items i JOIN lexicon_rollback_capture_contents c USING(content_sha256)
        WHERE i.snapshot_id=? AND i.question_index=?''',
            [id, index],
          )
          .single;
      final word = _decode(row);
      bytes += utf8.encode(jsonEncode(word.toJsonMap())).length;
      if (bytes > 8 * 1024 * 1024) {
        throw const PracticeContentPageLimitException();
      }
      result.add(word);
    }
    return List.unmodifiable(result);
  }

  WordEntry _decode(Map row) {
    final payload = row['word_json'] as String;
    if (sha256.convert(utf8.encode(payload)).toString() !=
        row['content_sha256']) {
      throw const FormatException('Rollback word checksum mismatch');
    }
    final word = WordEntry.fromJsonMap(
      (jsonDecode(payload) as Map).cast<String, Object?>(),
    );
    if ((word.id ?? 0) < 1 ||
        word.wordbookId < 1 ||
        word.id != row['word_id'] ||
        word.wordbookId != row['wordbook_id'] ||
        word.entryUid != row['entry_uid'] ||
        jsonEncode(word.toJsonMap()) != payload) {
      throw const FormatException(
        'Rollback word identity or representation mismatch',
      );
    }
    return word.copyWith(
      sourcePayloadJson: jsonEncode({
        'schema': 'lexicon.legacy.ref.v1',
        'word_id': word.id,
        'wordbook_id': word.wordbookId,
        'entry_uid': word.entryUid,
        'content_sha256': row['content_sha256'],
      }),
    );
  }
}

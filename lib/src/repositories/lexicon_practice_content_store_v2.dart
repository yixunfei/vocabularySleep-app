import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import '../models/practice_session_limits.dart';
import '../models/lexicon_practice_content_snapshot_v2.dart';
import '../services/database_service_native.dart';
import '../services/wordbook_scope_query.dart';

export '../models/lexicon_practice_content_snapshot_v2.dart';

part 'lexicon_practice_content_schema_v2.dart';
part 'lexicon_practice_content_capture_v2.dart';

/// Compact references only; canonical entries and edit payloads stay in their
/// existing stores. All tables belong to the complete isolated application DB.
class LexiconPracticeContentStoreV2 {
  LexiconPracticeContentStoreV2(Database db) : _db = db {
    assertIsolatedApplicationConnection(db);
    _ensurePracticeContentSchema(db);
  }
  LexiconPracticeContentStoreV2._(this._db);
  final Database _db;

  /// Invoke on a background isolate. The transaction fixes all references at
  /// one SQLite snapshot, including repeated occurrences and overlay versions.
  static LexiconPracticeContentSnapshotV2 capture(
    String applicationPath,
    int wordbookId,
    List<int> orderedIds, {
    String? requestId,
    PracticeContentScopeV2 scope = PracticeContentScopeV2.wordbook,
  }) {
    if (wordbookId < 1 ||
        orderedIds.isEmpty ||
        orderedIds.length > maxPracticeSessionWords ||
        orderedIds.any((id) => id < 1)) {
      throw ArgumentError('Invalid practice content queue');
    }
    final id = requestId ?? const Uuid().v4();
    // Share the durable identity validation with recovery definitions.
    LexiconPracticeContentSnapshotV2.fromJson(
      LexiconPracticeContentSnapshotV2(
        id,
        wordbookId,
        orderedIds.length,
        scope: scope,
      ).toJson(),
    );
    final db = sqlite3.open(applicationPath, mode: OpenMode.readWrite);
    try {
      assertIsolatedApplicationConnection(db);
      db.execute('PRAGMA foreign_keys=ON');
      db.execute('PRAGMA busy_timeout=5000');
      return LexiconPracticeContentStoreV2._(
        db,
      )._capture(id, wordbookId, orderedIds, scope);
    } finally {
      db.dispose();
    }
  }

  LexiconPracticeContentSnapshotV2 snapshot(String id) {
    final rows = _db.select(
      'SELECT wordbook_id,item_count,scope_kind FROM v2_practice_content_snapshots WHERE snapshot_id=?',
      [id],
    );
    if (rows.length != 1) throw StateError('Unknown practice content snapshot');
    return LexiconPracticeContentSnapshotV2(
      id,
      rows.single['wordbook_id'] as int,
      rows.single['item_count'] as int,
      scope: PracticeContentScopeV2.values.byName(
        rows.single['scope_kind'] as String,
      ),
    );
  }

  List<Map<String, Object?>> page(
    String id, {
    required int offset,
    required int limit,
  }) {
    if (offset < 0 || limit < 1 || limit > 60) {
      throw ArgumentError('Invalid practice content page');
    }
    final meta = snapshot(id);
    final rows = _db.select(
      '''
      SELECT i.*,s.book_id,s.book_item_id,s.entry_id,s.legacy_word_id,
        s.local_id,w.wordbook_id AS source_wordbook_id FROM v2_practice_content_items i
      JOIN v2_study_items s ON s.study_id=i.study_id AND s.local_id=i.word_id
      JOIN words w ON w.id=i.word_id
      WHERE i.snapshot_id=? AND i.question_index>=?
      ORDER BY i.question_index LIMIT ?
    ''',
      [id, offset, limit],
    );
    final expected = (meta.length - offset).clamp(0, limit);
    if (rows.length != expected ||
        rows.indexed.any((r) => r.$2['question_index'] != offset + r.$1)) {
      throw StateError('Incomplete practice content snapshot');
    }
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  List<Map<String, Object?>> positions(String id, List<int> positions) {
    final meta = snapshot(id);
    if (positions.length > 60 ||
        positions.any((index) => index < 0 || index >= meta.length)) {
      throw ArgumentError('Invalid pinned content positions');
    }
    if (positions.isEmpty) return const [];
    final rows = _db.select(
      '''
      SELECT i.*,s.book_id,s.book_item_id,s.entry_id,s.legacy_word_id,
        s.local_id,w.wordbook_id AS source_wordbook_id
      FROM json_each(?) j JOIN v2_practice_content_items i ON i.snapshot_id=? AND i.question_index=j.value
      JOIN v2_study_items s ON s.study_id=i.study_id AND s.local_id=i.word_id
      JOIN words w ON w.id=i.word_id ORDER BY CAST(j.key AS INTEGER)
    ''',
      [jsonEncode(positions), id],
    );
    if (rows.length != positions.length) {
      throw StateError('Missing pinned content positions');
    }
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }
}

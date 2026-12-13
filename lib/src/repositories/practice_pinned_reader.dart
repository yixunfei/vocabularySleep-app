import 'dart:convert';
import 'package:sqlite3/sqlite3.dart';
import '../models/lexicon_practice_content_snapshot_v2.dart';
import '../models/practice_pinned_recovery_checkpoint.dart';
import '../models/practice_recovered_session.dart';
import '../models/word_entry.dart';
import '../services/database_service_native.dart';
import 'practice_pinned_content_source.dart';

/// Shared read-only validation for runtime and sealed migration checkpoints.
class PracticePinnedReader {
  PracticePinnedReader(this.db) {
    if (db.autocommit) {
      throw StateError('Pinned validation requires a read snapshot');
    }
  }
  final Database db;
  List<int> recoveryIds(Map data) {
    assertIsolatedApplicationConnection(db);
    final pin = LexiconPracticeContentSnapshotV2.fromJson(
      data['contentSnapshot'],
    );
    final source = PracticePinnedContentSource.snapshot(db, pin.id);
    final meta = source.meta;
    if (meta['wordbook_id'] != pin.wordbookId ||
        meta['scope_kind'] != pin.scope.name ||
        meta['item_count'] != pin.length) {
      throw StateError('Pinned recovery snapshot scope mismatch');
    }
    final rows = db.select(
      'SELECT question_index,word_id FROM ${source.itemsSql} '
      'WHERE snapshot_id=? ORDER BY question_index LIMIT ?',
      [pin.id, pin.length + 1],
    );
    if (rows.length != pin.length ||
        rows.indexed.any((r) => r.$2['question_index'] != r.$1)) {
      throw StateError('Pinned recovery snapshot incomplete');
    }
    return rows.map((r) => r['word_id'] as int).toList();
  }

  PracticePinnedRecoveryCheckpoint readCheckpoint(
    String id, {
    required bool validateQueue,
  }) {
    assertIsolatedApplicationConnection(db);
    final sizes = db.select(
      '''SELECT length(CAST(definition_json AS BLOB)) AS definition_bytes,
      length(CAST(view_json AS BLOB)) AS view_bytes FROM practice_session_recovery WHERE session_id=?''',
      [id],
    );
    if (sizes.length != 1 ||
        (sizes.single['definition_bytes'] as int) > 16384 ||
        (sizes.single['view_bytes'] as int) > 2048) {
      throw const FormatException(
        'Missing or oversized pinned recovery metadata',
      );
    }
    final rows = db.select(
      '''SELECT r.session_id,r.format_version,r.definition_json,r.view_json,r.status,s.title,s.cursor,s.remembered,s.total FROM practice_session_recovery r
      JOIN practice_sessions s USING(session_id)
      WHERE r.session_id=?''',
      [id],
    );
    if (rows.length != 1 || rows.single['format_version'] != 3) {
      throw StateError('Missing pinned recovery session');
    }
    final source = PracticePinnedContentSource.session(db, id);
    final row = rows.single;
    final meta = source.meta;
    final checkpoint = PracticePinnedRecoveryCheckpoint(
      definition: row['definition_json'] as String,
      view: jsonDecode(row['view_json'] as String) as Map,
      status: row['status'] as String,
      cursor: row['cursor'] as int,
      remembered: row['remembered'] as int,
    );
    final pin = checkpoint.contentSnapshot;
    if (checkpoint.sessionId != id ||
        checkpoint.context.title != row['title'] ||
        pin.id != source.id ||
        pin.wordbookId != meta['wordbook_id'] ||
        pin.scope.name != meta['scope_kind'] ||
        pin.length != meta['item_count'] ||
        pin.length != row['total']) {
      throw const FormatException('Pinned recovery ledger scope mismatch');
    }
    if (validateQueue) validateLedger(id, pin, checkpoint);
    return checkpoint;
  }

  void validateLedger(
    String id,
    LexiconPracticeContentSnapshotV2 pin,
    PracticePinnedRecoveryCheckpoint checkpoint, {
    bool requireCanonicalQueue = false,
  }) {
    final source = PracticePinnedContentSource.snapshot(db, pin.id);
    final contentJoin = source.fresh
        ? 'LEFT JOIN lexicon_rollback_capture_contents c ON c.content_sha256=i.content_sha256'
        : '';
    final contentWord = source.fresh ? 'c.word_id' : 'i.word_id';
    // Both tables uniquely index positions per session/snapshot. Validate
    // their dense integer ranges before comparing the ordered identities.
    // One extra row detects oversized or damaged queues without scanning them.
    final counts = db
        .select(
          '''WITH queue AS (
      SELECT count(*) AS n, min(question_index) AS first, max(question_index) AS last,
        min(typeof(question_index)='integer' AND typeof(word_id)='integer') AS typed,
        json_group_array(CAST(word_id AS INTEGER)) AS ids
      FROM (SELECT question_index, word_id FROM practice_session_queue
        WHERE session_id=?1 ORDER BY question_index LIMIT ?3)
    ), content AS (
      SELECT count(*) AS n, min(question_index) AS first, max(question_index) AS last,
        min(typeof(question_index)='integer' AND typeof(word_id)='integer') AS typed,
        json_group_array(CAST(word_id AS INTEGER)) AS ids
      FROM (SELECT i.question_index, $contentWord AS word_id
        FROM ${source.itemTable} i $contentJoin
        WHERE i.snapshot_id=?2 ORDER BY i.question_index LIMIT ?3)
    )
    SELECT q.n=?3-1 AND q.first=0 AND q.last=?3-2 AND q.typed=1
      AND c.n=q.n AND c.first=q.first AND c.last=q.last AND c.typed=1
      AND c.ids=q.ids AS matching,
      (SELECT queue_json=q.ids FROM practice_sessions WHERE session_id=?1) AS canonical_queue
    FROM queue q CROSS JOIN content c''',
          [id, pin.id, pin.length + 1],
        )
        .single;
    if (counts['matching'] != 1) {
      throw const FormatException('Pinned recovery queue mismatch');
    }
    if (counts['canonical_queue'] != 1) {
      // Existing-session registration requires the exact JSON produced by
      // startSession. Read-only recovery also accepts equivalent JSON.
      if (requireCanonicalQueue) throw StateError('Session identity reused');
      if (!_matchesQueueJson(id, pin.length)) {
        throw const FormatException('Pinned recovery queue mismatch');
      }
    }
    if (db.select(
      'SELECT 1 FROM practice_answer_receipts WHERE session_id=? '
      'AND length(CAST(payload AS BLOB))>16384 LIMIT 1',
      [id],
    ).isNotEmpty) {
      throw const FormatException('Oversized pinned recovery receipt');
    }
    final receipts = db
        .select(
          r'''SELECT count(*) AS n,min(question_index) AS first,
      max(question_index) AS last,COALESCE(sum(json_extract(payload,'$.remembered')=1),0) AS remembered
      FROM practice_answer_receipts WHERE session_id=?''',
          [id],
        )
        .single;
    if (receipts['n'] != checkpoint.cursor ||
        receipts['remembered'] != checkpoint.remembered ||
        (checkpoint.cursor > 0 &&
            (receipts['first'] != 0 ||
                receipts['last'] != checkpoint.cursor - 1))) {
      throw const FormatException(
        'Pinned recovery receipt checkpoint mismatch',
      );
    }
  }

  bool _matchesQueueJson(String id, int length) {
    final json = db
        .select(
          '''SELECT json_array_length(queue_json) AS item_count,
      (SELECT count(*) FROM json_each(s.queue_json) j
        LEFT JOIN practice_session_queue q ON q.session_id=s.session_id AND q.question_index=CAST(j.key AS INTEGER)
        WHERE q.question_index IS NULL OR q.word_id IS NOT j.value) AS mismatches
      FROM practice_sessions s WHERE s.session_id=?''',
          [id],
        )
        .single;
    return json['item_count'] == length && json['mismatches'] == 0;
  }

  List<PracticeRecoveredAnswer> readPinnedRecoveryAnswers(
    String id,
    String snapshotId,
    int expectedCursor,
    int offset,
    int limit,
  ) {
    if (offset < 0 || limit < 1 || limit > 60) {
      throw ArgumentError('Invalid receipt page');
    }
    final checkpoint = readCheckpoint(id, validateQueue: false);
    if (checkpoint.cursor != expectedCursor ||
        checkpoint.contentSnapshot.id != snapshotId) {
      throw StateError('Stale pinned recovery checkpoint');
    }
    final sizes = db.select(
      '''SELECT question_index,length(CAST(payload AS BLOB)) AS bytes
      FROM practice_answer_receipts WHERE session_id=? AND question_index>=?
      ORDER BY question_index LIMIT ?''',
      [id, offset, limit],
    );
    final expected = (checkpoint.cursor - offset).clamp(0, limit);
    if (sizes.length != expected ||
        sizes.indexed.any(
          (r) =>
              r.$2['question_index'] != offset + r.$1 ||
              (r.$2['bytes'] as int) > 16384,
        )) {
      throw const FormatException('Missing or oversized pinned receipt');
    }
    final rows = db.select(
      'SELECT question_index,payload FROM practice_answer_receipts '
      'WHERE session_id=? AND question_index>=? ORDER BY question_index LIMIT ?',
      [id, offset, limit],
    );
    return [for (final row in rows) readAnswer(id, row)];
  }

  PracticeRecoveredAnswer readAnswer(String id, Map row) {
    final answer = PracticeRecoveredAnswer(
      row['question_index'] as int,
      row['payload'] as String,
    );
    final entry = WordEntry.fromJsonMap(
      (answer.data['entry'] as Map).cast<String, Object?>(),
    );
    validateAnswer(id, answer.index, entry, answer.data);
    return answer;
  }

  void validateAnswer(
    String id,
    int index,
    WordEntry entry,
    Map input, {
    bool requireCurrent = false,
  }) {
    final source = PracticePinnedContentSource.session(db, id);
    if (source.fresh) {
      source.validateFreshAnswer(
        index,
        entry,
        input,
        requireCurrent: requireCurrent,
      );
      return;
    }
    assertIsolatedApplicationConnection(db);
    final rollback = db
        .select(
          "SELECT 1 FROM sqlite_master WHERE type='table' AND name='lexicon_rollback_practice_bindings'",
        )
        .isNotEmpty;
    final bindings = rollback
        ? 'lexicon_rollback_practice_bindings'
        : 'v2_study_items';
    final rows = db.select(
      '''SELECT i.*,s.book_id,s.book_item_id,s.entry_id,w.wordbook_id
      FROM v2_practice_session_content b JOIN v2_practice_content_items i USING(snapshot_id)
      JOIN v2_practice_content_snapshots c USING(snapshot_id)
      JOIN $bindings s ON s.study_id=i.study_id AND s.local_id=i.word_id
      JOIN words w ON w.id=i.word_id
      ${rollback ? '' : 'JOIN v2_app_word_refs r ON r.word_id=i.word_id AND r.study_id=i.study_id'}
      WHERE b.session_id=? AND i.question_index=?''',
      [id, index],
    );
    if (rows.length != 1) throw StateError('Missing pinned answer identity');
    final row = rows.single;
    final reference = input['contentReference'];
    if (input['contentSnapshotId'] != row['snapshot_id'] ||
        entry.id != row['word_id'] ||
        entry.entryUid != row['study_id'] ||
        entry.wordbookId != row['wordbook_id'] ||
        reference is! Map ||
        reference.length != 9 ||
        !reference.containsKey('overlay_revision') ||
        reference['schema'] != 'lexicon.ref.v2' ||
        reference['overlay_revision'] != row['overlay_revision'] ||
        [
          'package_id',
          'study_id',
          'book_id',
          'book_item_id',
          'entry_id',
          'revision',
          'gloss_language',
        ].any((key) => reference[key] != row[key])) {
      throw StateError('Answer does not match pinned content reference');
    }
  }
}

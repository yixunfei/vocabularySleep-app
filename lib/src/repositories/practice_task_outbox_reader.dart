import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../models/practice_recovered_session.dart';
import '../models/word_entry.dart';
import 'practice_pinned_reader.dart';

Map<String, Object?> pinnedTaskIntent(Map input) => {
  'kind':
      (input['contentReference'] as Map?)?['schema'] == 'lexicon.legacy.ref.v1'
      ? 'lexicon.legacy.ref.v1'
      : 'lexicon.reference.v2',
  'entry': input['entry'],
  'contentSnapshotId': input['contentSnapshotId'],
  'contentReference': input['contentReference'],
};

/// Read-only intent validation inside the caller's transaction/snapshot.
class PracticeTaskOutboxReader {
  PracticeTaskOutboxReader(this.db) {
    if (db.autocommit) throw StateError('Outbox validation needs a snapshot');
  }

  final Database db;

  Map<String, Object?> readPayload(String id, int index) {
    final rows = db.select(
      '''SELECT CASE WHEN length(CAST(entry_json AS BLOB))<=16384
      THEN entry_json END AS payload FROM practice_task_outbox
      WHERE session_id=? AND question_index=?''',
      [id, index],
    );
    if (rows.length != 1 || rows.single['payload'] is! String) {
      throw const FormatException('Missing or oversized task intent');
    }
    return (jsonDecode(rows.single['payload'] as String) as Map)
        .cast<String, Object?>();
  }

  WordEntry validate(String id, int index, Map<String, Object?> payload) {
    final rows = db.select(
      '''SELECT CASE WHEN length(CAST(r.payload AS BLOB))<=16384
      THEN r.payload END AS payload,s.cursor,s.total,q.word_id,
      json_extract(s.queue_json,'\$[' || q.question_index || ']') AS json_word_id,
      json_type(s.queue_json,'\$[' || q.question_index || ']') AS json_word_type,
      json_array_length(s.queue_json) AS queue_length,
      c.format_version FROM practice_answer_receipts r
      JOIN practice_sessions s USING(session_id)
      JOIN practice_session_queue q USING(session_id,question_index)
      LEFT JOIN practice_session_recovery c USING(session_id)
      WHERE r.session_id=? AND r.question_index=?''',
      [id, index],
    );
    if (rows.length != 1 || rows.single['payload'] is! String) {
      throw const FormatException('Missing or oversized task receipt');
    }
    final row = rows.single;
    final answer = PracticeRecoveredAnswer(index, row['payload'] as String);
    final input = answer.data;
    if (answer.remembered ||
        input['addToTask'] != true ||
        index >= (row['cursor'] as int) ||
        (row['cursor'] as int) > (row['total'] as int) ||
        row['queue_length'] != row['total'] ||
        !['integer', 'null'].contains(row['json_word_type']) ||
        answer.wordId != row['word_id'] ||
        answer.wordId != row['json_word_id']) {
      throw const FormatException('Task intent differs from committed queue');
    }
    final pinned = row['format_version'] == 3;
    final expected = pinned ? pinnedTaskIntent(input) : input['entry'];
    if (jsonEncode(_orderedJson(payload)) !=
        jsonEncode(_orderedJson(expected))) {
      throw const FormatException('Task intent differs from committed answer');
    }
    final entry = WordEntry.fromJsonMap(
      (input['entry'] as Map).cast<String, Object?>(),
    );
    if (pinned) {
      PracticePinnedReader(db).validateAnswer(id, index, entry, input);
    } else if (input['contentSnapshotId'] != null ||
        input['contentReference'] != null) {
      throw const FormatException('Task intent lost pinned recovery metadata');
    }
    return entry;
  }

  void validateAll() {
    String? afterId;
    int? afterIndex;
    while (true) {
      final rows = db.select(
        'SELECT session_id,question_index FROM practice_task_outbox '
        '${afterId == null ? '' : 'WHERE (session_id,question_index)>(?,?)'} '
        'ORDER BY session_id,question_index LIMIT 64',
        afterId == null ? [] : [afterId, afterIndex],
      );
      if (rows.isEmpty) return;
      for (final row in rows) {
        final id = row['session_id'] as String;
        final index = row['question_index'] as int;
        validate(id, index, readPayload(id, index));
      }
      afterId = rows.last['session_id'] as String;
      afterIndex = rows.last['question_index'] as int;
    }
  }
}

Object? _orderedJson(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final key in keys) key: _orderedJson(value[key])};
  }
  if (value is List) return value.map(_orderedJson).toList();
  return value;
}

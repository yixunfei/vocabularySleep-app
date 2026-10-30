import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../models/practice_answer_commit.dart';
import 'practice_commit_trial_schema.dart';

enum PracticeCommitResult { committed, replayed }

/// 原子提交协议试验。调用方拥有连接；当前不接真实库或 UI。
/// 后续需通过异步执行器调用，不能在答题帧同步运行 SQLite。
final class SqlitePracticeCommitTrial {
  SqlitePracticeCommitTrial(this.database);

  final Database database;

  void initialize() =>
      _transaction(() => database.execute(practiceCommitTrialSchema));

  void startSession(String sessionId, List<int?> wordIds) {
    if (sessionId.trim().isEmpty || wordIds.isEmpty || wordIds.length > 10000) {
      throw ArgumentError('Invalid session or queue budget');
    }
    _transaction(() {
      final existing = database.select(
        'SELECT word_id FROM trial_queue WHERE session_id = ? '
        'ORDER BY question_index',
        [sessionId],
      );
      if (existing.isNotEmpty) {
        if (jsonEncode(existing.map((row) => row['word_id']).toList()) !=
            jsonEncode(wordIds)) {
          throw StateError('Session identity reused with a different queue');
        }
        return;
      }
      database.execute(
        'INSERT INTO trial_sessions(session_id, total) VALUES (?, ?)',
        [sessionId, wordIds.length],
      );
      final statement = database.prepare(
        'INSERT INTO trial_queue VALUES (?, ?, ?)',
      );
      try {
        for (var index = 0; index < wordIds.length; index++) {
          statement.execute([sessionId, index, wordIds[index]]);
        }
      } finally {
        statement.dispose();
      }
    });
  }

  PracticeCommitResult commit(PracticeAnswerCommit draft) => _transaction(() {
    final id = draft.question.sessionId;
    final index = draft.question.index;
    final payload = draft.payload;
    final previous = database.select(
      'SELECT payload FROM trial_answers '
      'WHERE session_id = ? AND question_index = ?',
      [id, index],
    );
    if (previous.isNotEmpty) {
      if (previous.single['payload'] != payload) {
        throw StateError('Conflicting answer replay');
      }
      return PracticeCommitResult.replayed;
    }
    final rows = database.select(
      'SELECT s.cursor, s.total, q.word_id FROM trial_sessions s '
      'JOIN trial_queue q ON q.session_id = s.session_id '
      'WHERE s.session_id = ? AND q.question_index = ?',
      [id, index],
    );
    if (rows.isEmpty ||
        rows.single['cursor'] != index ||
        rows.single['word_id'] != draft.wordId) {
      throw StateError('Answer does not match checkpoint');
    }
    database.execute('INSERT INTO trial_answers VALUES (?, ?, ?)', [
      id,
      index,
      payload,
    ]);
    _writeWordProjection(draft, payload);
    database.execute(
      'INSERT INTO trial_counts VALUES (?, 1, ?) '
      'ON CONFLICT(date_key) DO UPDATE SET reviewed = reviewed + 1, '
      'remembered = remembered + excluded.remembered',
      [draft.dateKey, draft.remembered ? 1 : 0],
    );
    database.execute(
      'UPDATE trial_sessions SET cursor = cursor + 1, '
      'remembered = remembered + ? WHERE session_id = ?',
      [draft.remembered ? 1 : 0, id],
    );
    if (index + 1 == rows.single['total']) {
      database.execute(
        'INSERT INTO trial_history SELECT session_id, total, remembered '
        'FROM trial_sessions WHERE session_id = ?',
        [id],
      );
    }
    return PracticeCommitResult.committed;
  });

  void _writeWordProjection(PracticeAnswerCommit draft, String payload) {
    final progress = draft.progress;
    if (progress == null) return;
    final rows = database.select(
      'SELECT revision FROM trial_progress WHERE word_id = ?',
      [progress.wordId],
    );
    final revision = rows.isEmpty ? 0 : rows.single['revision'] as int;
    if (revision != draft.expectedProgressRevision) {
      throw StateError('Stale word progress draft');
    }
    database.execute(
      'INSERT INTO trial_progress VALUES (?, ?, ?) '
      'ON CONFLICT(word_id) DO UPDATE SET revision = excluded.revision, '
      'payload = excluded.payload',
      [progress.wordId, revision + 1, jsonEncode(progress.toMap())],
    );
    database.execute('INSERT INTO trial_events VALUES (?, ?, ?, ?)', [
      draft.question.sessionId,
      draft.question.index,
      progress.wordId,
      payload,
    ]);
  }

  T _transaction<T>(T Function() action) {
    database.execute('BEGIN IMMEDIATE');
    try {
      final result = action();
      database.execute('COMMIT');
      return result;
    } catch (_) {
      database.execute('ROLLBACK');
      rethrow;
    }
  }
}

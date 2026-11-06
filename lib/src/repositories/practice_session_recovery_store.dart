part of 'native_practice_session_ledger.dart';

extension PracticeSessionRecoveryStore on NativePracticeSessionLedger {
  void registerRecovery(
    String definition,
    Map<String, Object?> view,
  ) => _owned(() {
    final data = PracticeRecoveryContext.validateDefinition(definition);
    final preferences = PracticeRecoveryContext.validateView(view);
    final id = data['sessionId'] as String;
    final queue = data['queue'] as List;
    startSession(
      id,
      data['title'] as String,
      queue.map((w) => (w as Map)['id'] as int?).toList(),
    );
    final previous = db.select(
      'SELECT definition_json FROM practice_session_recovery WHERE session_id=?',
      [id],
    );
    if (previous.isNotEmpty) {
      if (previous.single['definition_json'] != definition) {
        throw StateError('Recovery definition changed');
      }
      return;
    }
    final session = db.select(
      'SELECT cursor FROM practice_sessions WHERE session_id=?',
      [id],
    ).single;
    if (session['cursor'] != 0) {
      throw StateError('Cannot invent legacy recovery context');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    db.execute(
      "INSERT INTO practice_session_recovery VALUES(?,2,?,?,'active',?,?)",
      [id, definition, jsonEncode(preferences), now, now],
    );
  });

  void updateRecoveryView(
    String id,
    int cursor,
    Map<String, Object?> view,
  ) => _owned(() {
    final encoded = _validatedRecoveryView(id, cursor, view);
    db.execute(
      'UPDATE practice_session_recovery SET view_json=?,updated_at=? WHERE session_id=?',
      [encoded, DateTime.now().toUtc().toIso8601String(), id],
    );
  });

  // Answer commits validate before changing the cursor, then persist view and
  // status together: rewriting this row also copies its large queue definition.
  String _validatedRecoveryView(
    String id,
    int cursor,
    Map<String, Object?> view,
  ) {
    final preferences = PracticeRecoveryContext.validateView(view);
    final rows = db.select(
      'SELECT s.cursor,r.status FROM practice_sessions s JOIN practice_session_recovery r USING(session_id) WHERE session_id=?',
      [id],
    );
    if (rows.isEmpty ||
        rows.single['cursor'] != cursor ||
        rows.single['status'] == 'abandoned') {
      throw StateError('Stale recovery view');
    }
    return jsonEncode(preferences);
  }

  void setRecoveryStatus(String id, String status) => _owned(() {
    if (!['active', 'paused', 'abandoned'].contains(status)) {
      throw ArgumentError.value(status);
    }
    final rows = db.select(
      'SELECT status FROM practice_session_recovery WHERE session_id=?',
      [id],
    );
    if (rows.isEmpty) throw StateError('Missing complete recovery context');
    if (['completed', 'abandoned'].contains(rows.single['status'])) return;
    db.execute(
      'UPDATE practice_session_recovery SET status=?,updated_at=? WHERE session_id=?',
      [status, DateTime.now().toUtc().toIso8601String(), id],
    );
  });

  List<Map<String, Object?>> listRecovery(int limit, int offset) => _owned(() {
    if (limit < 1 || limit > 50 || offset < 0) {
      throw ArgumentError('Invalid recovery page');
    }
    return db
        .select(
          '''SELECT s.session_id,s.title,s.cursor,s.total,r.format_version,
      COALESCE(r.status,CASE WHEN s.cursor=s.total THEN 'completed' ELSE 'paused' END) AS status,
      r.created_at,r.updated_at FROM practice_sessions s
      LEFT JOIN practice_session_recovery r USING(session_id)
      ORDER BY CASE WHEN r.status IN ('active','paused') THEN 0 WHEN r.status='completed' THEN 1 ELSE 2 END,
      COALESCE(r.updated_at,'') DESC,s.rowid DESC LIMIT ? OFFSET ?''',
          [limit, offset],
        )
        .map(
          (r) => <String, Object?>{
            ...r,
            'recoverability': r['format_version'] == null
                ? 'legacy_context_missing'
                : r['format_version'] == 2
                ? 'complete'
                : 'unsupported_format',
          },
        )
        .toList();
  });

  PracticeRecoveredSession readRecovery(String id) => _owned(() {
    final rows = db.select(
      'SELECT s.*,r.definition_json,r.view_json,r.status,r.format_version FROM practice_sessions s LEFT JOIN practice_session_recovery r USING(session_id) WHERE session_id=?',
      [id],
    );
    if (rows.isEmpty) throw StateError('Missing recovery session');
    final row = rows.single;
    if (row['format_version'] != 2) {
      throw StateError(
        'Legacy or unsupported recovery format; committed data retained',
      );
    }
    final definition = row['definition_json'] as String;
    final data = PracticeRecoveryContext.validateDefinition(definition);
    final queue = data['queue'] as List;
    final ids = queue.map((w) => (w as Map)['id']).toList();
    if (data['sessionId'] != id ||
        data['title'] != row['title'] ||
        queue.length != row['total'] ||
        jsonEncode(ids) != row['queue_json']) {
      throw const FormatException('Recovery definition/ledger mismatch');
    }
    final storedQueue = db.select(
      'SELECT question_index,word_id FROM practice_session_queue WHERE session_id=? ORDER BY question_index',
      [id],
    );
    if (storedQueue.length != queue.length) {
      throw const FormatException('Recovery queue incomplete');
    }
    final words = <WordEntry>[];
    var batchWords = const <int, WordEntry>{};
    for (var i = 0; i < queue.length; i++) {
      if (i % 100 == 0) {
        final end = (i + 100).clamp(0, queue.length);
        batchWords = projections.getFullWordsByIds([
          for (var index = i; index < end; index++)
            if ((queue[index] as Map)['id'] case final int id when id > 0) id,
        ]);
      }
      final spec = queue[i] as Map;
      if (storedQueue[i]['question_index'] != i ||
          storedQueue[i]['word_id'] != spec['id']) {
        throw const FormatException('Recovery queue identity mismatch');
      }
      WordEntry? word;
      if (spec['id'] == null || (spec['id'] as int) <= 0) {
        word = WordEntry.fromJsonMap(
          (spec['temporary'] as Map).cast<String, Object?>(),
        );
      } else {
        word = batchWords[spec['id']];
      }
      if (word == null || !PracticeRecoveryContext.matches(spec, word)) {
        throw StateError('Recovery word deleted or identity changed');
      }
      words.add(word);
    }
    final answers = db
        .select(
          'SELECT question_index,payload FROM practice_answer_receipts WHERE session_id=? ORDER BY question_index',
          [id],
        )
        .map(
          (r) => PracticeRecoveredAnswer(
            r['question_index'] as int,
            r['payload'] as String,
          ),
        )
        .toList();
    final result = PracticeRecoveredSession(
      definition: definition,
      view: jsonDecode(row['view_json'] as String) as Map,
      status: row['status'] as String,
      cursor: row['cursor'] as int,
      words: words,
      answers: answers,
      contentIndex: PracticeContentIndex(words.map((w) => w.displayMeaning)),
    );
    if (answers.where((a) => a.remembered).length != row['remembered']) {
      throw const FormatException('Recovery remembered count mismatch');
    }
    // All external database data has passed the constructor and ledger checks.
    // Prewarm only small metadata; do not retain the parsed 50k queue tree.
    result.recoveryContext;
    return result;
  });
}

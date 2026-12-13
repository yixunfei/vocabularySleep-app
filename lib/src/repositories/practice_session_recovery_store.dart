part of 'native_practice_session_ledger.dart';

extension PracticeSessionRecoveryStore on NativePracticeSessionLedger {
  void registerRecovery(
    String definition,
    Map<String, Object?> view, {
    bool startPaused = false,
  }) => _owned(() {
    final data = PracticeRecoveryContext.validateDefinition(definition);
    final preferences = PracticeRecoveryContext.validateView(view);
    final id = data['sessionId'] as String;
    final title = data['title'] as String;
    final source = data['format'] == 3
        ? PracticePinnedContentSource.snapshot(
            db,
            LexiconPracticeContentSnapshotV2.fromJson(
              data['contentSnapshot'],
            ).id,
          )
        : null;
    source?.prepareRegistration();
    final previous = db.select(
      'SELECT definition_json FROM practice_session_recovery WHERE session_id=?',
      [id],
    );
    if (source != null && previous.isNotEmpty) {
      if (id.trim().isEmpty || title != title.trim()) {
        throw StateError('Session identity reused');
      }
      if (previous.single['definition_json'] != definition) {
        throw StateError('Recovery definition changed');
      }
      final checkpoint = _readPinnedCheckpoint(id, validateQueue: false);
      _pinnedReader.validateLedger(
        id,
        checkpoint.contentSnapshot,
        checkpoint,
        requireCanonicalQueue: true,
      );
      return;
    }
    final ids = source != null
        ? _pinnedRecoveryIds(data)
        : (data['queue'] as List).map((w) => (w as Map)['id'] as int?).toList();
    startSession(id, title, ids);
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
      'INSERT INTO practice_session_recovery(session_id,format_version,definition_json,view_json,status,created_at,updated_at) VALUES(?,?,?,?,?,?,?)',
      [
        id,
        data['format'],
        definition,
        jsonEncode(preferences),
        startPaused ? 'paused' : 'active',
        now,
        now,
      ],
    );
    if (source != null) {
      db.execute(
        'INSERT INTO ${source.bindings}(session_id,snapshot_id) VALUES(?,?)',
        [id, source.id],
      );
    }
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
                : r['format_version'] == 3
                ? 'pinned_content'
                : r['format_version'] == 2
                ? 'complete'
                : 'unsupported_format',
          },
        )
        .toList();
  });

  PracticeRecoveredSession readRecovery(String id) => _owned(
    () => PracticeLegacyRecoveryReader(
      db,
      projections.getFullWordsByIds,
    ).recover(id),
  );
}

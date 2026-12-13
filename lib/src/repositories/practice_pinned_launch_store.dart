part of 'native_practice_session_ledger.dart';

extension PracticePinnedLaunchStore on NativePracticeSessionLedger {
  /// Session registration, launch marker and cursor publication are one commit.
  /// Retrying a committed request cannot roll back a later launch's cursor.
  PracticePinnedRecoveryCheckpoint launchPinnedPractice(
    String definition,
    Map<String, Object?> view,
    PinnedPracticeLaunchCursor? rotation, {
    bool startPaused = false,
  }) => _owned(() {
    assertIsolatedApplicationConnection(db);
    final context = PracticeRecoveryContext.fromDefinition(definition);
    if (context.contentSnapshot == null) {
      throw ArgumentError('Pinned launch requires fixed content');
    }
    PracticeRecoveryContext.validateView(view);
    final source = PracticePinnedContentSource.snapshot(
      db,
      context.contentSnapshot!.id,
    );
    source.prepareRegistration();
    final encoded = jsonEncode(rotation?.toJson());
    final previous = db.select(
      'SELECT cursor_json FROM ${source.launches} WHERE session_id=?',
      [context.sessionId],
    );
    if (previous.isNotEmpty) {
      final saved = _readPinnedCheckpoint(
        context.sessionId,
        validateQueue: true,
      );
      if (previous.single['cursor_json'] != encoded ||
          saved.context.definition != definition) {
        throw StateError('Pinned launch identity changed');
      }
      return saved;
    }
    if (db.select('SELECT 1 FROM practice_sessions WHERE session_id=?', [
      context.sessionId,
    ]).isNotEmpty) {
      throw StateError('Existing session is not a new pinned launch');
    }
    final nextDashboard = _pinnedLaunchDashboard(context, rotation);
    registerRecovery(definition, view, startPaused: startPaused);
    if (nextDashboard != null) {
      projections.setSetting('practiceDashboard', nextDashboard);
    }
    db.execute(
      'INSERT INTO ${source.launches}(session_id,cursor_json) VALUES (?,?)',
      [context.sessionId, encoded],
    );
    return _readPinnedCheckpoint(context.sessionId, validateQueue: true);
  });

  String? _pinnedLaunchDashboard(
    PracticeRecoveryContext context,
    PinnedPracticeLaunchCursor? rotation,
  ) {
    if (rotation == null) {
      if (context.rotationSource != null ||
          context.rotationKey != null ||
          context.rotationSourceCount != null ||
          context.rotationBatchSize != null ||
          context.rotationCursorAdvance != null) {
        throw ArgumentError('Rotation launch requires cursor expectation');
      }
      return null;
    }
    final key = context.rotationKey?.trim() ?? '';
    final count = context.rotationSourceCount ?? 0;
    final size = context.rotationBatchSize ?? 0;
    if (context.rotationSource == null ||
        key.isEmpty ||
        count < 1 ||
        size < 1 ||
        rotation.expectedCursor < 0 ||
        rotation.startIndex < 0 ||
        rotation.startIndex >= count ||
        context.contentSnapshot!.length != size.clamp(1, count)) {
      throw ArgumentError('Invalid pinned rotation launch');
    }
    final raw = jsonDecode(projections.getSetting('practiceDashboard') ?? '{}');
    if (raw is! Map<String, dynamic>) {
      throw const FormatException('Invalid practice dashboard');
    }
    final rawCursors = raw['launchCursors'];
    if (rawCursors != null && rawCursors is! Map<String, dynamic>) {
      throw const FormatException('Invalid practice launch cursors');
    }
    final cursors = Map<String, dynamic>.from(rawCursors as Map? ?? {});
    final current = cursors[key] ?? 0;
    if (current is! int || current < 0 || current != rotation.expectedCursor) {
      throw StateError('Stale pinned launch cursor');
    }
    final advance = (context.rotationCursorAdvance ?? size).clamp(1, count);
    cursors[key] = (rotation.startIndex + advance) % count;
    raw['launchCursors'] = cursors;
    return jsonEncode(raw);
  }
}

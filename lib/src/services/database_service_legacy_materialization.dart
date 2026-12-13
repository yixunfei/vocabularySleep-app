part of 'database_service_native.dart';

extension AppDatabaseServiceLegacyMaterialization on AppDatabaseService {
  /// Reviews a private rollback candidate before its synchronous word writes.
  LexiconLegacyWriteScopeV2? prepareLegacyMaterializationScope() {
    assertIsolatedApplicationConnection(_db);
    if (!_db.autocommit) {
      throw StateError('Legacy rollback review requires idle connection');
    }
    final owner = PracticeWriterOwnership.acquire(dbPath);
    try {
      return _runInTransaction(
        () => LexiconLegacyWriteScopeV2.review(_db),
        immediate: true,
      );
    } finally {
      owner.close();
    }
  }

  /// Explicit isolated legacy rollback target only. Existing lexical child IDs
  /// are reconciled in place; source checkpoints are never opened here.
  void writeLegacyMaterialization({
    required int wordbookId,
    required String expectedLegacySha256,
    required LexiconLegacyMaterializationV2 materialized,
    LexiconLegacyWriteScopeV2? scope,
  }) {
    assertIsolatedApplicationConnection(_db);
    if (!_db.autocommit) {
      throw StateError('Legacy rollback write requires idle connection');
    }
    if (_db.select('PRAGMA foreign_keys').single.values.single != 1) {
      throw StateError('Legacy rollback write requires foreign keys');
    }
    final id = materialized.binding.localId;
    final verified = readLexiconLegacyMaterializationV2(
      payload: materialized.payload,
      localId: id,
    );
    if (jsonEncode(verified.binding.toJson()) !=
            jsonEncode(materialized.binding.toJson()) ||
        verified.contentSha256 != materialized.contentSha256 ||
        verified.content.toJson() != materialized.content.toJson()) {
      throw StateError('Legacy materialization wrapper mismatch');
    }
    final owner = PracticeWriterOwnership.acquire(dbPath);
    try {
      _runInTransaction<void>(() {
        final guard = LexiconLegacyWriteGuardV2.capture(_db, id, scope: scope);
        if (archiveShadowLegacyWordV2(_db, id, (_) {}) !=
                expectedLegacySha256 ||
            _db.select('SELECT wordbook_id FROM words WHERE id=?', [
                  id,
                ]).single['wordbook_id'] !=
                wordbookId) {
          throw StateError(
            'Legacy rollback word identity or reviewed content changed',
          );
        }
        final payload = materialized.payload;
        final prepared = _buildStoredWordRecord(
          id: id,
          wordbookId: wordbookId,
          word: payload.word,
          fields: payload.fields,
          rawContent: payload.rawContent,
          entryUid: payload.entryUid,
          primaryGloss: payload.primaryGloss,
          schemaVersion: payload.schemaVersion,
          sourcePayloadJson: payload.sourcePayloadJson,
          sortIndex: payload.sortIndex,
        );
        final values = <String, Object?>{
          ...prepared.row,
          'entry_uid': prepared.entryUid,
          'primary_gloss': prepared.primaryGloss,
          'schema_version': prepared.schemaVersion,
          'source_payload_json': prepared.sourcePayloadJson,
          'sort_index': prepared.sortIndex,
        };
        guard.verifyWrittenColumns(values.keys);
        _db.execute(
          'UPDATE words SET ${values.keys.map((k) => '"$k"=?').join(',')} WHERE id=?',
          [...values.values, id],
        );
        reconcileLexiconLegacyFieldsV2(_db, id, prepared.fields);
        final actual = _db.select(
          'SELECT ${values.keys.map((key) => '"$key"').join(',')} FROM words WHERE id=?',
          [id],
        ).single;
        if (jsonEncode({for (final key in values.keys) key: actual[key]}) !=
            jsonEncode(values)) {
          throw StateError(
            'Legacy rollback summary or search projection changed',
          );
        }
        // Retired words are intentionally absent from their source read scope.
        final restored = getFullWordsByIds([id])[id]!;
        readLexiconLegacyMaterializationV2(
          payload: restored.toPayload(),
          localId: id,
        );
        guard.verify(_db);
      }, immediate: scope != null);
    } finally {
      owner.close();
    }
  }
}

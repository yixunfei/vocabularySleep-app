part of 'native_practice_session_ledger.dart';

extension PracticeTaskOutboxConsumer on NativePracticeSessionLedger {
  /// Membership, legacy copies and acknowledgement share one SQLite commit.
  /// A receipt replay never inserts an acknowledged intent again.
  int consumeTaskOutbox({int limit = 64}) {
    if (limit < 1 || limit > 64) throw ArgumentError.value(limit);
    return _owned(() {
      final rows = db.select(
        'SELECT session_id, question_index FROM practice_task_outbox ORDER BY rowid LIMIT ?',
        [limit],
      );
      if (rows.isEmpty) return 0;
      final reader = PracticeTaskOutboxReader(db);
      final book = db
          .select("SELECT id FROM wordbooks WHERE path='builtin:task'")
          .single;
      final keys =
          (jsonDecode(projections.getSetting('taskWords') ?? '[]') as List)
              .cast<String>()
              .toSet();
      for (final row in rows) {
        final id = row['session_id'] as String;
        final index = row['question_index'] as int;
        final payload = reader.readPayload(id, index);
        final pinned =
            [
              'lexicon.reference.v2',
              'lexicon.legacy.ref.v1',
            ].contains(payload['kind']) ||
            db.select(
              'SELECT 1 FROM practice_session_recovery WHERE session_id=? AND format_version=3',
              [id],
            ).isNotEmpty;
        final archived = PracticeLegacyAdoptionArchive.find(db, id) != null;
        final entry = pinned || archived
            ? reader.validate(id, index, payload)
            : WordEntry.fromJsonMap(payload);
        // Deleted/replaced source words are terminal; temporary words are allowed.
        final fresh = payload['kind'] == 'lexicon.legacy.ref.v1';
        final valid = fresh
            ? PracticePinnedContentSource.currentWordMatches(db, entry)
            : entry.id == null ||
                  entry.id! <= 0 ||
                  db.select(
                    'SELECT 1 FROM words WHERE id=? AND wordbook_id=?',
                    [entry.id, entry.wordbookId],
                  ).isNotEmpty;
        if (valid) {
          final member = fresh
              ? _currentTaskEntry(entry)
              : archived
              ? _legacyAnswerEntry(id, index, entry, payload)
              : entry;
          if (archived &&
              entry.id != null &&
              entry.id! > 0 &&
              _archivedPracticeStudyId(entry.id!) != null &&
              !usesReferencedWordbookScope(db, book['id'] as int)) {
            throw StateError(
              'Archived practice task requires reference collection storage',
            );
          }
          keys.add(member.collectionReferenceKey);
          projections.upsertWord(book['id'] as int, member.toPayload());
        }
        db.execute(
          'DELETE FROM practice_task_outbox WHERE session_id=? AND question_index=?',
          [row['session_id'], row['question_index']],
        );
      }
      projections.setSetting('taskWords', jsonEncode(keys.toList()..sort()));
      return rows.length;
    });
  }

  WordEntry _currentTaskEntry(WordEntry entry) {
    final uid = entry.entryUid;
    if (uid != null &&
        db.select(
          'SELECT 1 FROM lexicon_rollback_study_items WHERE study_id=? AND word_id<>?',
          [uid, entry.id],
        ).isNotEmpty) {
      throw StateError('Task UID belongs to another source word');
    }
    return projections.getFullWordsByIds([entry.id!])[entry.id!]!;
  }
}

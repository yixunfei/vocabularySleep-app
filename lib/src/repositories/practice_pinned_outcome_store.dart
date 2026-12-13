part of 'native_practice_session_ledger.dart';

extension PracticePinnedOutcomeStore on NativePracticeSessionLedger {
  PinnedPracticeOutcome readPinnedOutcome(
    PracticePinnedRecoveryCheckpoint expected,
  ) => _owned(() => _preparePinnedOutcome(expected));

  List<int> readPinnedOutcomePositions(
    PracticePinnedRecoveryCheckpoint expected,
    PinnedPracticeSubset subset,
    int offset,
    int limit, {
    bool confirmedUnique = false,
  }) => _owned(() {
    if (offset < 0 || limit < 1 || limit > 60) {
      throw ArgumentError('Invalid outcome page');
    }
    final result = _preparePinnedOutcome(expected);
    final source = PracticePinnedContentSource.session(db, expected.sessionId);
    if (subset == PinnedPracticeSubset.all && !confirmedUnique) {
      return db
          .select(
            'SELECT question_index FROM ${source.itemTable} WHERE snapshot_id=? '
            'ORDER BY question_index LIMIT ? OFFSET ?',
            [result.checkpoint.contentSnapshot.id, limit, offset],
          )
          .map((row) => row['question_index'] as int)
          .toList();
    }
    return db
        .select(
          'SELECT question_index FROM temp.pinned_outcome_items WHERE ${_pinnedSubsetPredicate(subset)} '
          'ORDER BY first_index LIMIT ? OFFSET ?',
          [limit, offset],
        )
        .map((row) => row['question_index'] as int)
        .toList();
  });

  String _pinnedSubsetPredicate(PinnedPracticeSubset subset) =>
      switch (subset) {
        PinnedPracticeSubset.all => '1',
        PinnedPracticeSubset.remembered => 'remembered=1',
        PinnedPracticeSubset.reinforce => 'quality IN (1,3)',
      };

  PracticePinnedRecoveryCheckpoint _outcomeCheckpoint(
    PracticePinnedRecoveryCheckpoint expected, {
    bool replay = false,
  }) {
    final actual = _readPinnedCheckpoint(
      expected.sessionId,
      validateQueue: false,
    );
    if (actual.context.definition != expected.context.definition ||
        (replay
            ? actual.cursor < expected.cursor ||
                  actual.remembered < expected.remembered
            : actual.cursor != expected.cursor ||
                  actual.remembered != expected.remembered) ||
        (!replay && actual.status == 'abandoned')) {
      throw StateError('Stale pinned outcome checkpoint');
    }
    return actual;
  }

  PinnedPracticeOutcome _preparePinnedOutcome(
    PracticePinnedRecoveryCheckpoint expected,
  ) {
    final current = _outcomeCheckpoint(expected);
    final version =
        db.select('PRAGMA data_version').single.values.single as int;
    db.execute('''
      CREATE TEMP TABLE IF NOT EXISTS pinned_outcome_items(
        study_id TEXT PRIMARY KEY NOT NULL,first_index INTEGER NOT NULL,question_index INTEGER NOT NULL,
        remembered INTEGER NOT NULL,quality INTEGER NOT NULL,reasons TEXT NOT NULL);
      CREATE TEMP TABLE IF NOT EXISTS pinned_outcome_cache(
        session_id TEXT NOT NULL,snapshot_id TEXT NOT NULL,cursor INTEGER NOT NULL,
        remembered INTEGER NOT NULL,data_version INTEGER NOT NULL,summary TEXT NOT NULL);
    ''');
    final cache = db.select(
      'SELECT summary FROM temp.pinned_outcome_cache WHERE session_id=? '
      'AND snapshot_id=? AND cursor=? AND remembered=? AND data_version=?',
      [
        current.sessionId,
        current.contentSnapshot.id,
        current.cursor,
        current.remembered,
        version,
      ],
    );
    if (cache.length == 1) {
      return PinnedPracticeOutcome(
        current,
        jsonDecode(cache.single['summary'] as String) as Map,
      );
    }
    _validatePinnedLedger(current.sessionId, current.contentSnapshot, current);
    db.execute(
      'DELETE FROM temp.pinned_outcome_items; DELETE FROM temp.pinned_outcome_cache;',
    );
    final summary = _buildPinnedOutcome(current);
    db.execute('INSERT INTO temp.pinned_outcome_cache VALUES (?,?,?,?,?,?)', [
      current.sessionId,
      current.contentSnapshot.id,
      current.cursor,
      current.remembered,
      version,
      jsonEncode(summary.toJson()),
    ]);
    return summary;
  }

  PinnedPracticeOutcome _buildPinnedOutcome(
    PracticePinnedRecoveryCheckpoint current,
  ) {
    final qualities = {
      for (final quality in AnswerQuality.values) quality.storageValue: 0,
    };
    var objectiveAnswered = 0, objectiveCorrect = 0;
    final insert = db.prepare(
      'INSERT INTO temp.pinned_outcome_items VALUES (?,?,?,?,?,?) '
      'ON CONFLICT(study_id) DO UPDATE SET question_index=excluded.question_index,'
      'remembered=excluded.remembered,quality=excluded.quality,reasons=excluded.reasons',
    );
    try {
      for (var offset = 0; offset < current.cursor; offset += 60) {
        final rows = db.select(
          'SELECT question_index,payload FROM practice_answer_receipts '
          'WHERE session_id=? AND question_index>=? ORDER BY question_index LIMIT 60',
          [current.sessionId, offset],
        );
        for (final row in rows) {
          final answer = _readPinnedAnswer(current.sessionId, row);
          final key = AnswerQuality.fromSm2Quality(answer.quality).storageValue;
          qualities[key] = qualities[key]! + 1;
          if (answer.objectiveCorrect != null) objectiveAnswered++;
          if (answer.objectiveCorrect == true) objectiveCorrect++;
          // The validated content reference is the identity authority; the
          // legacy presentation DTO may normalize surrounding whitespace.
          final reference = answer.data['contentReference'] as Map;
          insert.execute([
            reference['schema'] == 'lexicon.legacy.ref.v1'
                ? 'legacy:${answer.wordId}'
                : reference['study_id'],
            answer.index,
            answer.index,
            answer.remembered ? 1 : 0,
            answer.quality,
            jsonEncode(answer.weakReasonIds.toSet().toList()),
          ]);
        }
      }
    } finally {
      insert.dispose();
    }
    final counts = db
        .select(
          'SELECT count(*) AS n,COALESCE(sum(remembered),0) AS remembered,'
          'COALESCE(sum(quality IN (1,3)),0) AS reinforce FROM temp.pinned_outcome_items',
        )
        .single;
    final reasons = db.select(
      'SELECT j.value,count(*) AS n FROM temp.pinned_outcome_items i,json_each(i.reasons) j '
      'WHERE i.remembered=0 GROUP BY j.value ORDER BY j.value LIMIT 257',
    );
    return PinnedPracticeOutcome(current, {
      'unique': counts['n'],
      'remembered': counts['remembered'],
      'reinforce': counts['reinforce'],
      'objectiveAnswered': objectiveAnswered,
      'objectiveCorrect': objectiveCorrect,
      'qualities': qualities,
      'reasons': {
        for (final row in reasons) row['value'] as String: row['n'] as int,
      },
    });
  }
}

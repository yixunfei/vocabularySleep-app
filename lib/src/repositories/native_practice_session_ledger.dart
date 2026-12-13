import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import '../models/answer_quality.dart';
import '../models/pinned_practice_outcome.dart';
import '../models/pinned_practice_launch_cursor.dart';

import '../services/learning/learning_performance_trace.dart';
import '../models/practice_recovery_context.dart';
import '../models/practice_session_limits.dart';
import '../models/practice_recovered_session.dart';
import '../models/practice_pinned_recovery_checkpoint.dart';
import '../models/lexicon_practice_content_snapshot_v2.dart';
import '../models/practice_persistence_batch.dart';
import '../models/practice_session_record.dart';
import '../models/settings_dto.dart';
import '../models/practice_answer_evaluation.dart';
import '../models/word_entry.dart';
import '../services/database_service_native.dart';
import '../services/learning/practice_answer_draft.dart';
import '../services/wordbook_scope_query.dart';
import 'practice_session_ledger_schema.dart';
import 'practice_writer_ownership.dart';
import 'practice_pinned_reader.dart';
import 'practice_pinned_content_source.dart';
import 'practice_task_outbox_reader.dart';
import 'practice_legacy_recovery_reader.dart';
import 'practice_legacy_adoption_archive.dart';

part 'practice_task_outbox_consumer.dart';
part 'practice_session_recovery_store.dart';
part 'practice_pinned_recovery_store.dart';
part 'practice_pinned_outcome_store.dart';
part 'practice_pinned_outcome_fork.dart';
part 'practice_pinned_launch_store.dart';

/// Explicitly acquired writer for an existing application database.
/// Callers must first drain and coordinate legacy writes, including startup recovery.
final class NativePracticeSessionLedger {
  NativePracticeSessionLedger._(this.db, this.owner, String path)
    : projections = AppDatabaseService.forPracticeWriter(db, path);

  final Database db;
  final String owner;
  final AppDatabaseService projections;

  static NativePracticeSessionLedger open({
    required String path,
    required String backupPath,
    required String owner,
  }) {
    if (owner.isEmpty || p.equals(p.absolute(path), p.absolute(backupPath))) {
      throw ArgumentError('A separate safety backup and owner are required');
    }
    if (!File(backupPath).existsSync()) {
      throw StateError('Safety backup missing');
    }
    final backup = sqlite3.open(backupPath, mode: OpenMode.readOnly);
    try {
      if (LearningPerformanceTrace.sync(
            'cold.backup_check',
            () => backup.select('PRAGMA quick_check').single.values.single,
          ) !=
          'ok') {
        throw StateError('Invalid safety backup');
      }
      backup.select('SELECT word_id FROM progress LIMIT 0');
      backup.select('SELECT key, value FROM settings LIMIT 0');
    } finally {
      backup.dispose();
    }
    final db = sqlite3.open(path, mode: OpenMode.readWrite);
    try {
      assertCompletedLexiconAdoption(db);
      db.execute('PRAGMA foreign_keys=ON; PRAGMA busy_timeout=250;');
      if (!PracticeWriterOwnership.isRecoverableOwner(owner)) {
        throw ArgumentError('Writer requires the mutex ownership protocol');
      }
      // The parent holds the path mutex until this worker has certainly exited.
      recoverGuardedPracticeLease(db);
      db.execute('BEGIN IMMEDIATE');
      try {
        preparePracticeSessionLedger(db);
        if (db
            .select('SELECT 1 FROM practice_writer_lease LIMIT 1')
            .isNotEmpty) {
          throw StateError(
            'Practice writer already acquired; explicit recovery required',
          );
        }
        db.execute('INSERT INTO practice_writer_lease(id,owner) VALUES(1,?)', [
          owner,
        ]);
        _seedDailyTotals(db);
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
      return NativePracticeSessionLedger._(db, owner, path);
    } catch (_) {
      db.dispose();
      rethrow;
    }
  }

  static void _seedDailyTotals(Database db) {
    final raw = db.select(
      "SELECT value FROM settings WHERE key='practiceDashboard'",
    );
    if (raw.isNotEmpty) {
      final value = jsonDecode(raw.single['value'] as String);
      if (value is! Map) {
        throw const FormatException('Invalid practice dashboard');
      }
      final before = PracticeDashboardState.fromJsonValue(value);
      if (before.date.isNotEmpty) {
        db.execute(
          'INSERT INTO practice_daily_totals VALUES(?,?,?,?) ON CONFLICT(date_key) DO UPDATE SET reviewed=excluded.reviewed,remembered=excluded.remembered,sessions=excluded.sessions',
          [
            before.date,
            before.todayReviewed,
            before.todayRemembered,
            before.todaySessions,
          ],
        );
      }
    }
  }

  void acquire() => projections.runPracticeWriterTransaction(() {
    final existing = db.select('SELECT owner FROM practice_writer_lease');
    if (existing.isNotEmpty) {
      if (existing.single['owner'] == owner) return;
      throw StateError('Practice writer already acquired');
    }
    db.execute('INSERT INTO practice_writer_lease(id,owner) VALUES(1,?)', [
      owner,
    ]);
    _seedDailyTotals(db);
  });

  void release() {
    db.execute('DELETE FROM practice_writer_lease WHERE owner=?', [owner]);
  }

  T _owned<T>(T Function() action) =>
      projections.runPracticeWriterTransaction(() {
        final previousWriting = db.select(
          'SELECT writing FROM practice_writer_lease WHERE owner=?',
          [owner],
        ).single['writing'];
        db.execute('UPDATE practice_writer_lease SET writing=1 WHERE owner=?', [
          owner,
        ]);
        if (db.updatedRows != 1) throw StateError('Practice ownership lost');
        final result = action();
        db.execute('UPDATE practice_writer_lease SET writing=? WHERE owner=?', [
          previousWriting,
          owner,
        ]);
        return result;
      });

  void startSession(String id, String title, List<int?> wordIds) {
    if (id.trim().isEmpty ||
        title.length > 512 ||
        wordIds.isEmpty ||
        wordIds.length > maxPracticeSessionWords) {
      throw ArgumentError('Invalid session metadata');
    }
    title = title.trim();
    _owned(() {
      final queue = jsonEncode(wordIds);
      final rows = db.select(
        'SELECT queue_json, title FROM practice_sessions WHERE session_id=?',
        [id],
      );
      if (rows.isNotEmpty) {
        if (rows.single['queue_json'] != queue ||
            rows.single['title'] != title) {
          throw StateError('Session identity reused');
        }
        return;
      }
      db.execute(
        'INSERT INTO practice_sessions(session_id,title,queue_json,total) VALUES(?,?,?,?)',
        [id, title, queue, wordIds.length],
      );
      final statement = db.prepare(
        'INSERT INTO practice_session_queue VALUES(?,?,?)',
      );
      try {
        for (var index = 0; index < wordIds.length; index++) {
          statement.execute([id, index, wordIds[index]]);
        }
      } finally {
        statement.dispose();
      }
    });
  }

  Map<String, Object?> commit(
    String id,
    int index,
    String payload,
  ) => _owned(() {
    if (id.trim().isEmpty ||
        id.length > 256 ||
        index < 0 ||
        utf8.encode(payload).length > 16384) {
      throw ArgumentError('Invalid submission envelope');
    }
    final previous = db.select(
      'SELECT payload FROM practice_answer_receipts WHERE session_id=? AND question_index=?',
      [id, index],
    );
    if (previous.isNotEmpty) {
      if (previous.single['payload'] != payload) {
        throw StateError('Conflicting answer replay');
      }
      return _result(id, true);
    }
    final row = db.select(
      'SELECT title,cursor,remembered,total FROM practice_sessions WHERE session_id=?',
      [id],
    ).single;
    final recovery = db.select(
      'SELECT status,format_version FROM practice_session_recovery WHERE session_id=?',
      [id],
    );
    if (recovery.isNotEmpty && recovery.single['status'] == 'abandoned') {
      throw StateError('Practice session was abandoned');
    }
    final total = row['total'] as int;
    if (index != row['cursor'] || index >= total) {
      throw StateError('Answer does not match current position');
    }
    final input = (jsonDecode(payload) as Map).cast<String, Object?>();
    final evaluation = PracticeAnswerEvaluation.fromPayload(input);
    final entry = WordEntry.fromJsonMap(
      (input['entry'] as Map).cast<String, Object?>(),
    );
    final queueWord = db.select(
      'SELECT word_id FROM practice_session_queue WHERE session_id=? AND question_index=?',
      [id, index],
    ).single['word_id'];
    if (entry.id != queueWord) {
      throw StateError('Answer word identity mismatch');
    }
    final wordId = entry.id;
    var effectEntry = entry;
    final pinned =
        recovery.isNotEmpty && recovery.single['format_version'] == 3;
    if (pinned) {
      _validatePinnedAnswer(id, index, entry, input);
    } else if (input.containsKey('contentSnapshotId') ||
        input.containsKey('contentReference')) {
      throw StateError('Pinned answer requires a pinned recovery session');
    } else {
      effectEntry = _legacyAnswerEntry(id, index, entry, input['entry']);
    }
    final recoveryViewJson = input['recoveryView'] == null
        ? null
        : _validatedRecoveryView(
            id,
            index,
            (input['recoveryView'] as Map).cast<String, Object?>(),
          );
    final now = DateTime.parse(input['createdAt'] as String).toLocal();
    final date = input['dateKey'] as String;
    final before = _dashboard();
    // Keep the captured local day even if the time zone changes before retry.
    final beforeMap = before.toJsonMap();
    beforeMap['date'] = before.date == date ? _dateKey(now) : '';
    final draft = PracticeAnswerDraft.prepare(
      before: PracticeDashboardState.fromJsonValue(beforeMap),
      rememberedWords: _remembered(),
      entry: effectEntry,
      remembered: input['remembered'] as bool,
      answerQuality: evaluation.quality,
      addToWrongNotebook: input['addToWrongNotebook'] as bool,
      weakReasonIds: (input['weakReasonIds'] as List).cast<String>(),
      previousProgress: wordId == null
          ? null
          : projections.getWordMemoryProgressByWordIds([wordId])[wordId],
      now: now,
    );
    final next = draft.dashboard.toJsonMap();
    final remembered = input['remembered'] as bool;
    _applyDailyTotals(before, next, date, remembered, index == 0);
    next['lastSessionTitle'] = row['title'];
    if (index == 0) {
      next['totalSessions'] = before.totalSessions + 1;
    }
    db.execute(
      'INSERT INTO practice_answer_receipts(session_id,question_index,payload) VALUES(?,?,?)',
      [id, index, payload],
    );
    db.execute(
      'UPDATE practice_sessions SET cursor=cursor+1,remembered=remembered+? WHERE session_id=?',
      [remembered ? 1 : 0, id],
    );
    // Keep the complete recovery definition untouched while updating its row
    // only once. Validation above still observes the pre-answer cursor.
    final viewColumn = recoveryViewJson == null ? '' : 'view_json=?,';
    db.execute(
      'UPDATE practice_session_recovery SET ${viewColumn}status=?,updated_at=? WHERE session_id=?',
      [
        ?recoveryViewJson,
        index + 1 == total ? 'completed' : 'active',
        DateTime.now().toUtc().toIso8601String(),
        id,
      ],
    );
    if (index + 1 == total) {
      next['history'] = [
        _history(id, row['title'] as String, total, now),
        ...before.history.map((h) => h.toMap()),
      ].take(practiceSessionHistoryLimit).toList();
    }
    _persistProjection(draft, next, row['title'] as String, remembered);
    if (!remembered && input['addToTask'] == true) {
      db.execute(
        'INSERT INTO practice_task_outbox(session_id,question_index,entry_json) VALUES(?,?,?)',
        [
          id,
          index,
          jsonEncode(pinned ? pinnedTaskIntent(input) : input['entry']),
        ],
      );
    }
    return _result(id, false);
  });

  WordEntry _legacyAnswerEntry(
    String id,
    int index,
    WordEntry entry,
    Object? submitted,
  ) {
    final wordId = entry.id;
    final archive = PracticeLegacyAdoptionArchive.find(db, id);
    if (archive != null) {
      final original = wordId != null && wordId > 0
          ? archive.words([wordId])[wordId]
          : _archivedTemporaryPracticeWord(archive, id, index);
      if (original == null ||
          jsonEncode(
                PracticeTrackedEntrySnapshot.fromWordEntry(
                  original,
                ).toJsonMap(),
              ) !=
              jsonEncode(submitted)) {
        throw StateError(
          'Answer differs from archived legacy practice content',
        );
      }
    }
    if (wordId == null || wordId <= 0) return entry;
    final words = db.select(
      'SELECT wordbook_id,word,entry_uid FROM words WHERE id=?',
      [wordId],
    );
    if (words.length != 1 || words.single['wordbook_id'] != entry.wordbookId) {
      throw StateError('Answer content was deleted or replaced');
    }
    if (archive != null) {
      final studyId = _archivedPracticeStudyId(wordId);
      if (studyId != null) {
        if (words.single['entry_uid'] != studyId) {
          throw StateError(
            'Archived answer has a mismatched current study identity',
          );
        }
        // The original receipt still describes the word presented to the user.
        return entry.copyWith(entryUid: studyId);
      }
    }
    if (words.single['word'] != entry.word ||
        (words.single['entry_uid'] ?? '') != (entry.entryUid ?? '')) {
      throw StateError('Answer content was deleted or replaced');
    }
    return entry;
  }

  WordEntry _archivedTemporaryPracticeWord(
    PracticeLegacyAdoptionArchive archive,
    String id,
    int index,
  ) {
    final raw =
        db.select(
              'SELECT definition_json FROM practice_session_recovery WHERE session_id=?',
              [id],
            ).single['definition_json']
            as String;
    archive.verifyDefinition(raw);
    final queue =
        PracticeRecoveryContext.validateDefinition(raw)['queue'] as List;
    return WordEntry.fromJsonMap(
      ((queue[index] as Map)['temporary'] as Map).cast<String, Object?>(),
    );
  }

  String? _archivedPracticeStudyId(int wordId) {
    final tables = db.select(
      '''SELECT name FROM sqlite_master WHERE type='table'
      AND name IN ('v2_app_word_refs','lexicon_rollback_study_items')''',
    );
    if (tables.isEmpty) return null;
    final table = tables.single['name'] == 'v2_app_word_refs'
        ? 'v2_app_word_refs'
        : 'lexicon_rollback_study_items';
    return db.select('SELECT study_id FROM $table WHERE word_id=?', [
          wordId,
        ]).singleOrNull?['study_id']
        as String?;
  }

  void _applyDailyTotals(
    PracticeDashboardState before,
    Map<String, Object?> next,
    String date,
    bool remembered,
    bool first,
  ) {
    db.execute(
      'INSERT INTO practice_daily_totals VALUES(?,1,?,?) ON CONFLICT(date_key) DO UPDATE SET reviewed=reviewed+1,remembered=remembered+excluded.remembered,sessions=sessions+excluded.sessions',
      [date, remembered ? 1 : 0, first ? 1 : 0],
    );
    final displayDate = before.date.compareTo(date) > 0 ? before.date : date;
    final daily = db.select(
      'SELECT sessions, reviewed, remembered FROM practice_daily_totals WHERE date_key=?',
      [displayDate],
    ).single;
    next['date'] = displayDate;
    next['todaySessions'] = daily['sessions'];
    next['todayReviewed'] = daily['reviewed'];
    next['todayRemembered'] = daily['remembered'];
  }

  void _persistProjection(
    PracticeAnswerDraft draft,
    Map<String, Object?> next,
    String title,
    bool remembered,
  ) {
    projections.persistPracticeBatch(
      PracticePersistenceBatch(
        dashboard: PracticeDashboardState.fromJsonValue(next),
        rememberedWords: draft.rememberedWords,
        progress: [if (draft.progress != null) draft.progress!],
        events: [
          if (draft.progress != null)
            PracticeMemoryEventWrite(
              wordId: draft.progress!.wordId,
              eventKind: remembered ? 'remembered' : 'weak',
              quality: draft.quality.toSm2Quality(),
              weakReasonIds: remembered ? const [] : draft.weakReasonIds,
              sessionTitle: title,
              createdAt: draft.createdAt,
            ),
        ],
      ),
    );
  }

  PracticeDashboardState _dashboard() => PracticeDashboardState.fromJsonValue(
    jsonDecode(projections.getSetting('practiceDashboard') ?? '{}'),
  );

  Set<String> _remembered() =>
      (jsonDecode(projections.getSetting('rememberedWords') ?? '[]') as List)
          .cast<String>()
          .toSet();

  Map<String, Object?> _result(String id, bool replayed) => {
    'replayed': replayed,
    'cursor': db.select(
      'SELECT cursor FROM practice_sessions WHERE session_id=?',
      [id],
    ).single['cursor'],
    'dashboard': _dashboard().toJsonMap(),
    if (db.select(
      'SELECT 1 FROM practice_session_recovery WHERE session_id=? AND format_version=3',
      [id],
    ).isNotEmpty)
      'pinnedCheckpoint': _readPinnedCheckpoint(id, validateQueue: false),
  };

  Map<String, Object?> _history(
    String id,
    String title,
    int total,
    DateTime now,
  ) {
    final reasons = <String, List<String>>{};
    final qualityCounts = <String, int>{};
    var objectiveAnswered = 0;
    var objectiveCorrect = 0;
    for (final row in db.select(
      'SELECT payload FROM practice_answer_receipts WHERE session_id=? ORDER BY question_index',
      [id],
    )) {
      final answer = jsonDecode(row['payload'] as String) as Map;
      final evaluation = PracticeAnswerEvaluation.fromPayload(answer);
      qualityCounts.update(
        evaluation.quality.storageValue,
        (n) => n + 1,
        ifAbsent: () => 1,
      );
      if (evaluation.objectiveCorrect != null) {
        objectiveAnswered++;
        if (evaluation.objectiveCorrect == true) objectiveCorrect++;
      }
      final word = WordEntry.fromJsonMap(
        (answer['entry'] as Map).cast<String, Object?>(),
      );
      final key = word.stableIdentityKey;
      if (answer['remembered'] == true) {
        reasons.remove(key);
      } else {
        final raw = (answer['weakReasonIds'] as List)
            .cast<String>()
            .where(practiceWeakReasonIds.contains)
            .toSet()
            .toList();
        reasons[key] = raw.isEmpty ? ['recall'] : raw;
      }
    }
    final counts = <String, int>{};
    for (final reason in reasons.values.expand((r) => r)) {
      counts.update(reason, (n) => n + 1, ifAbsent: () => 1);
    }
    final remembered =
        db.select(
              'SELECT remembered FROM practice_sessions WHERE session_id=?',
              [id],
            ).single['remembered']
            as int;
    return PracticeSessionRecord(
      title: title,
      practicedAt: now,
      total: total,
      remembered: remembered,
      weakReasonCounts: counts,
      qualityCounts: qualityCounts,
      objectiveAnswered: objectiveAnswered,
      objectiveCorrect: objectiveCorrect,
    ).toMap();
  }

  void close() {
    try {
      db.execute('DELETE FROM practice_writer_lease WHERE owner=?', [owner]);
    } finally {
      db.dispose();
    }
  }

  static String _dateKey(DateTime time) =>
      '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';
}

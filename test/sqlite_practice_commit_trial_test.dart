import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/practice_answer_commit.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/repositories/sqlite_practice_commit_trial.dart';

void main() {
  late Directory directory;
  late Database db;
  late SqlitePracticeCommitTrial store;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('practice_commit_');
    db = sqlite3.open('${directory.path}/trial.sqlite');
    store = SqlitePracticeCommitTrial(db)..initialize();
  });
  tearDown(() {
    db.dispose();
    directory.deleteSync(recursive: true);
  });

  PracticeAnswerCommit answer({
    String session = 's',
    int index = 0,
    int? wordId = 7,
    bool remembered = true,
    int revision = 0,
  }) => PracticeAnswerCommit(
    question: PracticeQuestionIdentity(sessionId: session, index: index),
    wordId: wordId,
    remembered: remembered,
    createdAt: DateTime.utc(2026, 10, 30, 8),
    dateKey: '2026-10-30',
    expectedProgressRevision: revision,
    progress: wordId == null || wordId <= 0
        ? null
        : WordMemoryProgress(
            wordId: wordId,
            timesPlayed: revision + 1,
            timesCorrect: remembered ? revision + 1 : 0,
          ),
  );

  int count(String table) =>
      db.select('SELECT COUNT(*) AS n FROM $table').single['n'] as int;

  for (final journal in ['delete', 'wal']) {
    for (final stage in ['before-commit', 'after-commit']) {
      test('process termination $journal/$stage recovers atomically', () async {
        db.execute('PRAGMA journal_mode = $journal');
        db.dispose();
        final result = await Process.run('dart', [
          'run',
          'test/support/practice_commit_crash_worker.dart',
          '${directory.path}/trial.sqlite',
          stage,
        ], runInShell: Platform.isWindows);
        // 总是在断言前重新打开，确保 tearDown 仍持有有效连接。
        db = sqlite3.open('${directory.path}/trial.sqlite');
        store = SqlitePracticeCommitTrial(db)..initialize();
        expect(
          result.exitCode,
          73,
          reason: '${result.stdout}\n${result.stderr}',
        );
        final committed = stage == 'after-commit';
        for (final table in [
          'trial_answers',
          'trial_progress',
          'trial_events',
          'trial_counts',
          'trial_history',
        ]) {
          expect(count(table), committed ? 1 : 0, reason: table);
        }
        expect(
          store.commit(answer()),
          committed
              ? PracticeCommitResult.replayed
              : PracticeCommitResult.committed,
        );
        expect(db.select('SELECT * FROM trial_counts').single['reviewed'], 1);
        expect(count('trial_history'), 1);
      });
    }
  }

  test('database lock failure keeps the draft available for retry', () {
    store.startSession('s', [7]);
    final draft = answer();
    final blocker = sqlite3.open('${directory.path}/trial.sqlite');
    try {
      blocker.execute('BEGIN IMMEDIATE');
      expect(() => store.commit(draft), throwsA(isA<SqliteException>()));
      blocker.execute('ROLLBACK');
      expect(count('trial_answers'), 0);
      expect(store.commit(draft), PracticeCommitResult.committed);
    } finally {
      blocker.dispose();
    }
  });

  test(
    'commits all projections and completion once, replay survives reopen',
    () {
      store.startSession('s', [7]);
      final draft = answer();
      expect(store.commit(draft), PracticeCommitResult.committed);
      db.dispose();
      db = sqlite3.open('${directory.path}/trial.sqlite');
      store = SqlitePracticeCommitTrial(db)..initialize();
      store.startSession('s', [7]);
      expect(store.commit(draft), PracticeCommitResult.replayed);
      expect(count('trial_answers'), 1);
      expect(count('trial_events'), 1);
      expect(count('trial_history'), 1);
      expect(db.select('SELECT * FROM trial_counts').single['reviewed'], 1);
      expect(db.select('SELECT * FROM trial_progress').single['revision'], 1);
      expect(db.select('SELECT * FROM trial_sessions').single['cursor'], 1);
    },
  );

  for (final table in [
    'trial_answers',
    'trial_progress',
    'trial_events',
    'trial_counts',
    'trial_history',
  ]) {
    test('interruption at $table rolls back and retains retryable draft', () {
      store.startSession('s', [7]);
      final draft = answer();
      db.execute(
        'CREATE TRIGGER interrupt BEFORE INSERT ON $table '
        "BEGIN SELECT RAISE(ABORT, 'injected failure'); END",
      );
      expect(() => store.commit(draft), throwsA(isA<SqliteException>()));
      for (final projection in [
        'trial_answers',
        'trial_progress',
        'trial_events',
        'trial_counts',
        'trial_history',
      ]) {
        expect(count(projection), 0, reason: projection);
      }
      expect(
        db.select('SELECT cursor FROM trial_sessions').single['cursor'],
        0,
      );
      db.execute('DROP TRIGGER interrupt');
      expect(store.commit(draft), PracticeCommitResult.committed);
      expect(store.commit(draft), PracticeCommitResult.replayed);
    });
  }

  test('checkpoint update failure rolls back every preceding projection', () {
    store.startSession('s', [7]);
    db.execute(
      'CREATE TRIGGER interrupt BEFORE UPDATE ON trial_sessions '
      "BEGIN SELECT RAISE(ABORT, 'checkpoint failure'); END",
    );
    expect(() => store.commit(answer()), throwsA(isA<SqliteException>()));
    expect(count('trial_answers'), 0);
    expect(count('trial_progress'), 0);
    expect(count('trial_counts'), 0);
    expect(count('trial_events'), 0);
  });

  test('same word at two positions has two events and two reviews', () {
    store.startSession('s', [7, 7]);
    store.commit(answer());
    store.commit(answer(index: 1, revision: 1, remembered: false));
    expect(count('trial_events'), 2);
    expect(db.select('SELECT * FROM trial_counts').single['reviewed'], 2);
    expect(db.select('SELECT * FROM trial_counts').single['remembered'], 1);
    expect(db.select('SELECT * FROM trial_history').single['remembered'], 1);
  });

  test('temporary words count without creating word projections', () {
    store.startSession('s', [null, 0]);
    store.commit(answer(wordId: null));
    store.commit(answer(index: 1, wordId: 0));
    expect(count('trial_progress'), 0);
    expect(count('trial_events'), 0);
    expect(count('trial_answers'), 2);
    expect(count('trial_history'), 1);
  });

  test('conflicting replay and changed initial queue are rejected', () {
    store.startSession('s', [7]);
    store.commit(answer());
    expect(() => store.commit(answer(remembered: false)), throwsStateError);
    expect(() => store.startSession('s', [8]), throwsStateError);
    expect(db.select('SELECT * FROM trial_counts').single['reviewed'], 1);
  });

  test('unknown session, wrong word and skipped position cannot commit', () {
    store.startSession('s', [7, 8]);
    expect(() => store.commit(answer(session: 'unknown')), throwsStateError);
    expect(() => store.commit(answer(wordId: 8)), throwsStateError);
    expect(() => store.commit(answer(index: 1, wordId: 8)), throwsStateError);
    expect(count('trial_answers'), 0);
  });

  test('cross-session stale progress rolls back and requires a new draft', () {
    store.startSession('s', [7]);
    store.startSession('other', [7]);
    store.commit(answer());
    expect(() => store.commit(answer(session: 'other')), throwsStateError);
    expect(count('trial_answers'), 1);
    expect(
      store.commit(answer(session: 'other', revision: 1)),
      PracticeCommitResult.committed,
    );
    expect(count('trial_events'), 2);
  });

  test(
    'deleted word projection does not erase ledger or repeat old answer',
    () {
      store.startSession('s', [7, 7]);
      final draft = answer();
      store.commit(draft);
      db.execute('DELETE FROM trial_progress WHERE word_id = 7');
      expect(store.commit(draft), PracticeCommitResult.replayed);
      expect(count('trial_progress'), 0);
      expect(count('trial_events'), 1);
      expect(db.select('SELECT * FROM trial_sessions').single['cursor'], 1);
    },
  );

  test(
    'queue initialization is atomic and does not overwrite prior session',
    () {
      db.execute(
        'CREATE TRIGGER interrupt BEFORE INSERT ON trial_queue '
        'WHEN NEW.question_index = 1 BEGIN '
        "SELECT RAISE(ABORT, 'queue failure'); END",
      );
      expect(
        () => store.startSession('s', [7, 8]),
        throwsA(isA<SqliteException>()),
      );
      expect(count('trial_sessions'), 0);
      expect(count('trial_queue'), 0);
    },
  );

  test('bounded immutable draft refuses incomplete word projection', () {
    expect(
      () => PracticeAnswerCommit(
        question: const PracticeQuestionIdentity(sessionId: 's', index: 0),
        wordId: 7,
        remembered: true,
        createdAt: DateTime.utc(2026),
        dateKey: '2026-10-30',
      ),
      throwsArgumentError,
    );
    expect(
      () => PracticeAnswerCommit(
        question: const PracticeQuestionIdentity(sessionId: 's', index: 0),
        wordId: null,
        remembered: true,
        createdAt: DateTime.utc(2026),
        dateKey: '2026-10-30',
        weakReasonIds: ['x' * 17000],
      ),
      throwsArgumentError,
    );
  });
}

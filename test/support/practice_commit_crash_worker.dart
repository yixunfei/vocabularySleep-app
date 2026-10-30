import 'dart:io';

import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/practice_answer_commit.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/repositories/sqlite_practice_commit_trial.dart';

// 独立 Dart 进程退出，故意不 dispose，让 SQLite 在下次打开时恢复日志。
void main(List<String> args) {
  final db = sqlite3.open(args[0]);
  final store = SqlitePracticeCommitTrial(db)..initialize();
  store.startSession('s', [7]);
  if (args[1] == 'before-commit') {
    db.createFunction(
      functionName: 'crash_process',
      argumentCount: const AllowedArgumentCount(0),
      function: (_) => exit(73),
    );
    db.execute(
      'CREATE TEMP TRIGGER crash BEFORE INSERT ON trial_history '
      'BEGIN SELECT crash_process(); END',
    );
  }
  store.commit(
    PracticeAnswerCommit(
      question: const PracticeQuestionIdentity(sessionId: 's', index: 0),
      wordId: 7,
      remembered: true,
      createdAt: DateTime.utc(2026, 10, 30, 8),
      dateKey: '2026-10-30',
      progress: const WordMemoryProgress(
        wordId: 7,
        timesPlayed: 1,
        timesCorrect: 1,
      ),
    ),
  );
  exit(73);
}

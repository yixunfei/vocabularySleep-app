import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_wal_history_v2.dart';

Future<void> main(List<String> args) async {
  final root = await Directory(args[0]).resolveSymbolicLinks();
  final database = p.join(root, 'application.sqlite');
  final timeline = await LexiconApplicationWalTimelineV2.open(
    rehearsalRoot: root,
    databasePath: database,
    timelineDirectory: p.join(root, 'timeline'),
    budget: const LexiconApplicationWalBudgetV2(
      archiveBytesLimit: 1024 * 1024,
      rotateAtWalBytes: 5000,
    ),
  );
  try {
    final db = sqlite3.open(database, mode: OpenMode.readWrite);
    try {
      db.execute('PRAGMA wal_autocheckpoint=1');
      db.execute("UPDATE transaction_sample SET state='child-first'");
      db.execute("UPDATE transaction_sample SET state='child-last'");
    } finally {
      db.dispose();
    }

    Future<void> waitForTermination() async {
      stdout.writeln('${args[1]}:$pid');
      await stdout.flush();
      await stdin.drain<void>();
    }

    switch (args[1]) {
      case 'live':
        await waitForTermination();
      case 'sealed':
        await timeline.rotate(epoch: 1, afterSeal: waitForTermination);
      default:
        throw ArgumentError('Unknown interruption point');
    }
  } finally {
    timeline.close();
  }
}

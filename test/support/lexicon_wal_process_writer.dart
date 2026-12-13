import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

// Explicit subprocess fixture. Never open a database outside the marked
// temporary root assigned to the parent test.
Future<void> main(List<String> args) async {
  final root = await Directory(args[0]).resolveSymbolicLinks();
  final marker = File(p.join(root, '.practice-process-test'));
  final expected = p.join(root, 'application.sqlite');
  if (await marker.resolveSymbolicLinks() != marker.path ||
      await File(expected).resolveSymbolicLinks() != expected) {
    throw StateError('Invalid WAL process fixture');
  }
  final db = sqlite3.open(expected, mode: OpenMode.readWrite);
  try {
    db.select('SELECT version FROM lexicon_isolation_meta').single;
    if (db.select('PRAGMA journal_mode').single.values.single != 'wal') {
      throw StateError('Fixture does not have an active WAL');
    }
    db.execute('PRAGMA cache_size=4; PRAGMA wal_autocheckpoint=1;');
    switch (args[1]) {
      case 'interrupt':
        db.execute("UPDATE unknown_rows SET value=x'44' WHERE id=42");
        db.execute('''
          BEGIN IMMEDIATE;
          WITH RECURSIVE rows(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM rows WHERE n<80)
          INSERT INTO unknown_rows(value) SELECT randomblob(4096) FROM rows;
        ''');
        stdout.writeln('uncommitted:$pid');
        await stdout.flush();
        await stdin.drain<void>(); // The parent force-terminates this process.
      case 'resume':
        db.execute("UPDATE unknown_rows SET value=x'55' WHERE id=42");
        stdout.writeln('committed:$pid');
      default:
        throw ArgumentError('Unexpected phase');
    }
  } finally {
    db.dispose();
  }
}

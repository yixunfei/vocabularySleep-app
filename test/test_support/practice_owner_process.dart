import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_writer_ownership.dart';

void main(List<String> args) {
  final lock = PracticeWriterOwnership.acquire(args[0]);
  final db = sqlite3.open(args[0]);
  db.execute('BEGIN IMMEDIATE');
  db.execute('INSERT INTO practice_writer_lease(id,owner) VALUES(1,?)', [
    '${PracticeWriterOwnership.ownerPrefix}11111111-1111-4111-8111-111111111111',
  ]);
  db.execute('COMMIT');
  if (args[1] == 'transaction') {
    db.execute('BEGIN IMMEDIATE');
    db.execute('UPDATE practice_writer_lease SET writing=1');
    db.execute(
      "INSERT INTO settings(key,value) VALUES('ownership-fault','uncommitted')",
    );
  }
  stdout.writeln('READY');
  // Retain both connections until the parent terminates this entire process.
  stdin.transform(utf8.decoder).transform(const LineSplitter()).listen((_) {
    db.dispose();
    lock.close();
    exit(23);
  });
}

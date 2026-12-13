import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import '../models/lexicon_application_delta_v2.dart';
import 'lexicon_application_checkpoint_v2.dart';
import 'lexicon_shadow_audit_v2.dart';

part 'lexicon_application_delta_replay_v2.dart';

Future<LexiconApplicationDeltaV2> createLexiconApplicationDeltaV2({
  required String beforePath,
  required String afterPath,
  required String outputRoot,
}) => Isolate.run(() => _createDelta(beforePath, afterPath, outputRoot));

Future<LexiconApplicationDeltaV2> _createDelta(
  String before,
  String after,
  String output,
) async {
  final a = await LexiconApplicationCheckpointV2.open(before);
  LexiconApplicationCheckpointV2? b;
  try {
    b = await LexiconApplicationCheckpointV2.open(after);
    final left = a.audit, right = b.audit;
    for (final key in ['schema_sha256', 'user_version', 'application_id']) {
      if (left[key] != right[key]) {
        throw StateError(
          'Delta requires identical schema and database identity',
        );
      }
    }
    final root = await Directory(output).resolveSymbolicLinks();
    final token = const Uuid().v4().replaceAll('-', '');
    final staging = await Directory(root).createTemp('.d-$token-');
    final delta = sqlite3.open(p.join(staging.path, 'delta.sqlite'));
    final tables = <String>[];
    try {
      delta.execute(
        'CREATE TABLE images(side INTEGER NOT NULL,table_name TEXT NOT NULL,ordinal INTEGER NOT NULL,payload TEXT NOT NULL,PRIMARY KEY(side,table_name,ordinal)) WITHOUT ROWID',
      );
      delta.execute('BEGIN IMMEDIATE');
      for (final name in (left['tables'] as Map).keys.cast<String>()) {
        if (jsonEncode((left['tables'] as Map)[name]) ==
            jsonEncode((right['tables'] as Map)[name])) {
          continue;
        }
        tables.add(name);
        for (final entry in [(0, a), (1, b)]) {
          var ordinal = 0;
          for (final row in readLexiconApplicationTableV2(
            entry.$2.db,
            name,
            (entry.$2.audit['tables'] as Map)[name] as Map,
          )) {
            delta.execute('INSERT INTO images VALUES(?,?,?,?)', [
              entry.$1,
              name,
              ++ordinal,
              row,
            ]);
          }
        }
      }
      delta.execute('COMMIT');
    } finally {
      delta.dispose();
    }
    await a.verify();
    await b.verify();
    final manifest = {
      'format': 'lexicon.application-delta.v1',
      'before': left,
      'after': right,
      'changed_tables': tables,
      'payload': await lexiconCheckpointEvidenceV2(
        p.join(staging.path, 'delta.sqlite'),
      ),
      'switch_allowed': false,
      'redistribution_allowed': false,
    };
    final encoded = utf8.encode(jsonEncode(manifest));
    if (encoded.length > 8 * 1024 * 1024) {
      throw StateError('Delta manifest limit');
    }
    await File(
      p.join(staging.path, 'delta.json'),
    ).writeAsBytes(encoded, flush: true);
    final destination = p.join(root, 'd-$token');
    await staging.rename(destination);
    return LexiconApplicationDeltaV2(
      destination,
      tables.length,
      left['fingerprint'] as String,
      right['fingerprint'] as String,
    );
  } finally {
    b?.close();
    a.close();
  }
}

String _deltaQuote(String value) => '"${value.replaceAll('"', '""')}"';

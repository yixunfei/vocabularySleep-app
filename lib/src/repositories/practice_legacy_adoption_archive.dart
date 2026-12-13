import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import '../models/word_entry.dart';

const adoptedLegacyPracticeTables = [
  'legacy_adoption_practice_sessions',
  'legacy_adoption_practice_words',
];

/// Read-only snapshots of the original format-2 word projections. Recovery
/// definitions, queue rows, and receipts remain in the original ledger.
final class PracticeLegacyAdoptionArchive {
  PracticeLegacyAdoptionArchive._(this.db, this.id, this._definitionSha);

  final Database db;
  final String id;
  final String _definitionSha;

  static bool exists(Database db) => db.select('''
    SELECT 1 FROM sqlite_master WHERE type='table'
    AND name='legacy_adoption_practice_sessions'
  ''').isNotEmpty;

  static PracticeLegacyAdoptionArchive? find(Database db, String id) {
    if (!exists(db)) return null;
    final rows = db.select(
      '''
      SELECT version, definition_sha FROM legacy_adoption_practice_sessions
      WHERE session_id=?
    ''',
      [id],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    if (row['version'] != 1) {
      throw StateError('Unknown legacy practice archive');
    }
    return PracticeLegacyAdoptionArchive._(
      db,
      id,
      row['definition_sha'] as String,
    );
  }

  void verifyDefinition(String definition) {
    if (_digest(definition) != _definitionSha) {
      throw StateError('Archived legacy practice definition changed');
    }
  }

  Map<int, WordEntry> words(List<int> ids) {
    if (ids.length > 100) throw ArgumentError.value(ids.length, 'ids.length');
    if (ids.isEmpty) return const {};
    final rows = db.select(
      '''
      SELECT word_id,entry_json,entry_sha FROM legacy_adoption_practice_words
      WHERE session_id=? AND word_id IN (${List.filled(ids.length, '?').join(',')})
    ''',
      [id, ...ids],
    );
    return {for (final row in rows) row['word_id'] as int: _decode(row)};
  }

  static WordEntry _decode(Row row) {
    final raw = row['entry_json'] as String;
    if (_digest(raw) != row['entry_sha']) {
      throw StateError('Archived legacy practice word changed');
    }
    final word = WordEntry.fromJsonMap(
      (jsonDecode(raw) as Map).cast<String, Object?>(),
    );
    if (word.id != row['word_id'] || word.word.isEmpty) {
      throw StateError('Archived legacy practice word identity changed');
    }
    return word;
  }
}

void createLegacyAdoptionPracticeArchive(Database db) => db.execute('''
  CREATE TABLE legacy_adoption_practice_sessions(
    session_id TEXT PRIMARY KEY REFERENCES practice_session_recovery(session_id),
    version INTEGER NOT NULL CHECK(version=1), definition_sha TEXT NOT NULL);
  CREATE TABLE legacy_adoption_practice_words(
    session_id TEXT NOT NULL REFERENCES legacy_adoption_practice_sessions(session_id),
    word_id INTEGER NOT NULL CHECK(word_id>0), entry_json TEXT NOT NULL,
    entry_sha TEXT NOT NULL, PRIMARY KEY(session_id,word_id));
''');

void addLegacyAdoptionPracticeSession(
  Database db,
  String id,
  String definition,
) => db.execute('INSERT INTO legacy_adoption_practice_sessions VALUES(?,1,?)', [
  id,
  _digest(definition),
]);

void archiveLegacyAdoptionPracticeWord(
  PreparedStatement insert,
  String id,
  WordEntry word,
) {
  final wordId = word.id;
  if (wordId == null || wordId <= 0) return;
  final raw = jsonEncode(word.toJsonMap());
  if (utf8.encode(raw).length > 4 * 1024 * 1024) {
    throw const FormatException(
      'Archived legacy practice word exceeds size limit',
    );
  }
  final roundTrip = WordEntry.fromJsonMap(
    (jsonDecode(raw) as Map).cast<String, Object?>(),
  );
  if (jsonEncode(roundTrip.toJsonMap()) != raw) {
    throw StateError('Legacy practice word cannot be frozen losslessly');
  }
  insert.execute([id, wordId, raw, _digest(raw)]);
}

void sealLegacyAdoptionPracticeArchive(Database db) {
  for (final table in adoptedLegacyPracticeTables) {
    for (final verb in ['INSERT', 'UPDATE', 'DELETE']) {
      db.execute(
        '''CREATE TRIGGER ${table}_${verb.toLowerCase()}_immutable
        BEFORE $verb ON $table BEGIN
        SELECT RAISE(ABORT, 'Legacy adoption practice archive is immutable'); END''',
      );
    }
  }
}

String _digest(String value) => sha256.convert(utf8.encode(value)).toString();

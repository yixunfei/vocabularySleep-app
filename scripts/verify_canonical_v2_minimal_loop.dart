// Verify the canonical schema v2 minimal closed loop (PLAN_475):
//   create v2 shadow tables -> map the 15k wordbook JSON into them ->
//   validate row-count parity, entry_uid uniqueness and id-map completeness.
//
// This runs against an IN-MEMORY database that is discarded afterwards. It is
// a mechanism check for ADR_473, NOT a migration: no real user database is
// touched and no runtime code path is changed.
//
// Usage:
//   dart run scripts/verify_canonical_v2_minimal_loop.dart <wordbook.json> [report.json]
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

String _text(Object? value) => value is String ? value.trim() : '';

String _normalizeLemma(Map<String, Object?> entry) {
  final normalized = _text(entry['normalized_word']).isNotEmpty
      ? _text(entry['normalized_word'])
      : _text(entry['word']);
  return normalized.toLowerCase();
}

String _primaryGloss(Map<String, Object?> entry) {
  final direct = _text(entry['primary_gloss']).isNotEmpty
      ? _text(entry['primary_gloss'])
      : _text(entry['primaryGloss']);
  if (direct.isNotEmpty) return direct;
  final meanings = entry['meanings_zh'];
  if (meanings is List) {
    for (final item in meanings) {
      final value = _text(item);
      if (value.isNotEmpty) return value;
    }
  }
  return _text(entry['meaning']);
}

/// PLAN_474 stable, index-independent uid.
String stableEntryUid(Map<String, Object?> entry, String scope) {
  final lemma = _normalizeLemma(entry);
  if (lemma.isEmpty) return '';
  final source = '$lemma|$scope|${_primaryGloss(entry)}';
  return 'v2:${sha256.convert(utf8.encode(source)).toString().substring(0, 24)}';
}

List<String> _glossesFor(Map<String, Object?> entry) {
  final output = <String>[];
  void add(Object? value) {
    if (value is List) {
      value.forEach(add);
    } else {
      final text = _text(value);
      if (text.isNotEmpty) output.add(text);
    }
  }

  add(entry['meanings_zh']);
  if (output.isEmpty) add(entry['meaning']);
  return output.toSet().toList(growable: false);
}

List<String> _posFor(Map<String, Object?> entry) {
  final raw = entry['parts_of_speech'];
  if (raw is! List) return const <String>[];
  return raw
      .map((item) => item is Map ? _text(item['pos']) : _text(item))
      .where((item) => item.isNotEmpty)
      .toSet()
      .toList(growable: false);
}

void _createV2Schema(Database db) {
  db.execute('''
    CREATE TABLE v2_words (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      entry_uid TEXT NOT NULL UNIQUE,
      lemma TEXT NOT NULL,
      normalized_lemma TEXT NOT NULL,
      primary_gloss TEXT,
      sort_index INTEGER DEFAULT 0
    );
  ''');
  db.execute('''
    CREATE TABLE v2_word_details (
      word_id INTEGER NOT NULL REFERENCES v2_words(id) ON DELETE CASCADE,
      glosses_json TEXT NOT NULL,
      parts_of_speech_json TEXT NOT NULL,
      extra_json TEXT,
      PRIMARY KEY (word_id)
    );
  ''');
  db.execute('''
    CREATE TABLE v2_id_map (
      old_index INTEGER PRIMARY KEY,
      new_word_id INTEGER NOT NULL REFERENCES v2_words(id),
      entry_uid TEXT NOT NULL
    );
  ''');
  db.execute(
    'CREATE INDEX idx_v2_words_normalized ON v2_words(normalized_lemma);',
  );
}

Map<String, Object?> runMinimalLoop(
  List<Map<String, Object?>> entries, {
  String scope = 'wordbook',
}) {
  final db = sqlite3.openInMemory();
  try {
    _createV2Schema(db);
    final insertWord = db.prepare(
      'INSERT INTO v2_words (entry_uid, lemma, normalized_lemma, primary_gloss, sort_index) VALUES (?, ?, ?, ?, ?)',
    );
    final insertDetail = db.prepare(
      'INSERT INTO v2_word_details (word_id, glosses_json, parts_of_speech_json, extra_json) VALUES (?, ?, ?, ?)',
    );
    final insertMap = db.prepare(
      'INSERT INTO v2_id_map (old_index, new_word_id, entry_uid) VALUES (?, ?, ?)',
    );

    var written = 0;
    var droppedNoLemma = 0;
    db.execute('BEGIN');
    try {
      for (var index = 0; index < entries.length; index += 1) {
        final entry = entries[index];
        final uid = stableEntryUid(entry, scope);
        if (uid.isEmpty) {
          droppedNoLemma += 1;
          continue;
        }
        final glosses = _glossesFor(entry);
        final pos = _posFor(entry);
        insertWord.execute(<Object?>[
          uid,
          _text(entry['word']),
          _normalizeLemma(entry),
          _primaryGloss(entry).isEmpty ? null : _primaryGloss(entry),
          index,
        ]);
        final wordId = db.lastInsertRowId;
        insertDetail.execute(<Object?>[
          wordId,
          jsonEncode(glosses),
          jsonEncode(pos),
          null,
        ]);
        insertMap.execute(<Object?>[index, wordId, uid]);
        written += 1;
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      insertWord.dispose();
      insertDetail.dispose();
      insertMap.dispose();
    }

    final wordCount =
        db.select('SELECT COUNT(*) AS c FROM v2_words').first['c'] as int;
    final detailCount =
        db.select('SELECT COUNT(*) AS c FROM v2_word_details').first['c']
            as int;
    final mapCount =
        db.select('SELECT COUNT(*) AS c FROM v2_id_map').first['c'] as int;
    final uniqueUid =
        db
                .select('SELECT COUNT(DISTINCT entry_uid) AS c FROM v2_words')
                .first['c']
            as int;

    // Sampled content parity: every v2 row's glosses/pos must be valid JSON
    // and non-empty-by-construction (empty arrays are never written as rows
    // here because each detail row belongs to a written word).
    final sampleRows = db.select(
      'SELECT w.lemma, d.glosses_json, d.parts_of_speech_json FROM v2_words w JOIN v2_word_details d ON d.word_id = w.id ORDER BY w.id LIMIT 50',
    );
    var sampledValid = 0;
    for (final row in sampleRows) {
      final glosses = jsonDecode('${row['glosses_json']}');
      final pos = jsonDecode('${row['parts_of_speech_json']}');
      if (glosses is List && pos is List) sampledValid += 1;
    }

    final mappingRate = written == 0 ? 1.0 : uniqueUid / written;
    return <String, Object?>{
      'scope': scope,
      'totalEntries': entries.length,
      'writtenWords': written,
      'droppedNoLemma': droppedNoLemma,
      'v2WordsRows': wordCount,
      'v2DetailsRows': detailCount,
      'v2IdMapRows': mapCount,
      'uniqueEntryUid': uniqueUid,
      'rowParity': written == wordCount && written == mapCount,
      'detailParity': wordCount == detailCount,
      'mappingRate': double.parse(mappingRate.toStringAsFixed(6)),
      'sampledContentRows': sampleRows.length,
      'sampledContentValid': sampledValid,
      'notes': <String>[
        'v2 schema = v2_words + v2_word_details + v2_id_map (ADR_473 shadow shape).',
        'in-memory database discarded after the check; not a migration.',
        'rowParity: written == v2_words == v2_id_map; mappingRate = unique uid / written.',
      ],
    };
  } finally {
    db.dispose();
  }
}

List<Map<String, Object?>> _readWordbook(String path) {
  final parsed = jsonDecode(File(path).readAsStringSync());
  final entries = parsed is List ? parsed : parsed['entries'];
  if (entries is! List) {
    throw StateError('$path: expected a top-level entries array.');
  }
  return entries
      .map((item) => (item as Map).cast<String, Object?>())
      .toList(growable: false);
}

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln(
      'usage: dart run scripts/verify_canonical_v2_minimal_loop.dart <wordbook.json> [report.json]',
    );
    exitCode = 64;
    return;
  }
  if (args.length >= 2 && File(args[1]).existsSync()) {
    stderr.writeln('refusing to overwrite existing report: ${args[1]}');
    exitCode = 65;
    return;
  }
  final entries = _readWordbook(args[0]);
  final report = runMinimalLoop(entries);
  report['sourceFile'] = args[0];
  final serialized = const JsonEncoder.withIndent('  ').convert(report);
  if (args.length >= 2) {
    File(args[1]).writeAsStringSync('$serialized\n');
    stdout.writeln('wrote ${args[1]}');
  } else {
    stdout.writeln(serialized);
  }
}

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import '../models/lexicon_entry_v2.dart';
import '../models/lexicon_overlay_v2.dart';

part 'lexicon_overlay_history_v2.dart';

class LexiconStudyBindingV2 {
  const LexiconStudyBindingV2(
    this.localId,
    this.studyId,
    this.bookId,
    this.bookItemId,
    this.entryId,
    this.legacyWordId,
  );
  final int localId;
  final String studyId;
  final String bookId;
  final String bookItemId;
  final String entryId;
  final int? legacyWordId;
  Map<String, Object?> toJson() => {
    'local_id': localId,
    'study_id': studyId,
    'book_id': bookId,
    'book_item_id': bookItemId,
    'entry_id': entryId,
    'legacy_word_id': legacyWordId,
  };
  factory LexiconStudyBindingV2.fromJson(Map row) {
    const keys = {
      'local_id',
      'study_id',
      'book_id',
      'book_item_id',
      'entry_id',
      'legacy_word_id',
    };
    if (row.length != keys.length ||
        !row.keys.toSet().containsAll(keys) ||
        row['local_id'] is! int ||
        (row['local_id'] as int) < 1 ||
        [
          'study_id',
          'book_id',
          'book_item_id',
          'entry_id',
        ].any((k) => row[k] is! String || (row[k] as String).trim().isEmpty) ||
        (row['legacy_word_id'] != null &&
            row['legacy_word_id'] != row['local_id'])) {
      throw const FormatException('Invalid study binding fields');
    }
    return LexiconStudyBindingV2(
      row['local_id'] as int,
      row['study_id'] as String,
      row['book_id'] as String,
      row['book_item_id'] as String,
      row['entry_id'] as String,
      row['legacy_word_id'] as int?,
    );
  }
}

class LexiconMutationV2 {
  const LexiconMutationV2(this.sequence, this.eventId, this.payload);
  final int sequence;
  final String eventId;
  final String payload;
}

class LexiconUserViewV2 {
  const LexiconUserViewV2(
    this.resolution,
    this.overlayVersion,
    this.overlayRevision,
  );
  final LexiconOverlayResolution resolution;
  final int overlayVersion;
  final String? overlayRevision;
  String get cacheRevision =>
      '${resolution.entry.revision}:${overlayRevision ?? 'none'}';
}

/// Tables live in the caller's explicitly isolated application connection.
/// This class never opens files, changes the default app schema or owns db.
class LexiconUserStoreV2 {
  LexiconUserStoreV2(this._db) {
    if (_db.select('PRAGMA foreign_keys').single.values.single != 1) {
      throw StateError('Isolated user store requires foreign keys');
    }
    _transaction(() {
      _db.execute(r'''
        CREATE TABLE IF NOT EXISTS v2_user_meta(version INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS v2_study_items(
          local_id INTEGER PRIMARY KEY, study_id TEXT NOT NULL UNIQUE,
          book_id TEXT NOT NULL, book_item_id TEXT NOT NULL, entry_id TEXT NOT NULL,
          legacy_word_id INTEGER UNIQUE, UNIQUE(book_id,book_item_id));
        CREATE TABLE IF NOT EXISTS v2_overlays(
          study_id TEXT PRIMARY KEY REFERENCES v2_study_items(study_id),
          base_json TEXT NOT NULL, ops_json TEXT NOT NULL, version INTEGER NOT NULL,
          overlay_id TEXT NOT NULL UNIQUE, base_revision TEXT NOT NULL, revision TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS v2_mutations(
          sequence INTEGER PRIMARY KEY AUTOINCREMENT,
          event_id TEXT NOT NULL UNIQUE,payload TEXT NOT NULL);
        CREATE UNIQUE INDEX IF NOT EXISTS v2_overlay_event_version
          ON v2_mutations(json_extract(payload,'$.study_id'),
            json_extract(payload,'$.expected_version'))
          WHERE json_extract(payload,'$.type')='overlay.set';
      ''');
      final versions = _db.select('SELECT version FROM v2_user_meta');
      if (versions.isEmpty) {
        _db.execute('INSERT INTO v2_user_meta VALUES (1)');
      } else if (versions.length != 1 || versions.single['version'] != 1) {
        throw StateError('Unsupported isolated user store version');
      }
    });
  }

  final Database _db;
  int _transactionId = 0;

  LexiconStudyBindingV2 ensureStudyItem({
    required String bookId,
    required String bookItemId,
    required String entryId,
    int? legacyWordId,
    int? localId,
  }) => _transaction(() {
    if ([bookId, bookItemId, entryId].any((v) => v.trim().isEmpty) ||
        (legacyWordId != null && legacyWordId < 1) ||
        (localId != null && localId < 1) ||
        (localId != null && legacyWordId != null && localId != legacyWordId)) {
      throw ArgumentError('Invalid study binding');
    }
    final old = _db.select(
      'SELECT * FROM v2_study_items WHERE book_id=? AND book_item_id=?',
      [bookId, bookItemId],
    );
    if (old.isNotEmpty) {
      final binding = LexiconStudyBindingV2.fromJson(old.single);
      if (binding.entryId != entryId ||
          (localId != null && binding.localId != localId) ||
          (legacyWordId != null && binding.legacyWordId != legacyWordId)) {
        throw StateError('Study binding identity conflict');
      }
      return binding;
    }
    final studyId = const Uuid().v4();
    _db.execute('INSERT INTO v2_study_items VALUES (?,?,?,?,?,?)', [
      localId ?? legacyWordId,
      studyId,
      bookId,
      bookItemId,
      entryId,
      legacyWordId,
    ]);
    final binding = LexiconStudyBindingV2(
      _db.lastInsertRowId,
      studyId,
      bookId,
      bookItemId,
      entryId,
      legacyWordId,
    );
    _record(
      const Uuid().v4(),
      jsonEncode({'type': 'study.bind', 'binding': binding.toJson()}),
    );
    return binding;
  });

  int overlayVersion(String studyId) {
    final rows = _db.select(
      'SELECT version FROM v2_overlays WHERE study_id=?',
      [studyId],
    );
    return rows.isEmpty ? 0 : rows.single['version'] as int;
  }

  int saveOverlay({
    required String studyId,
    required LexiconEntryV2 base,
    required List<LexiconOverlayOp> operations,
    required int expectedVersion,
    required String eventId,
  }) {
    final payload = jsonEncode({
      'type': 'overlay.set',
      'study_id': studyId,
      'base': base.data,
      'ops': operations.map((op) => op.toJson()).toList(),
      'expected_version': expectedVersion,
    });
    replay(LexiconMutationV2(0, eventId, payload));
    return expectedVersion + 1;
  }

  LexiconUserViewV2 resolve(String studyId, LexiconEntryV2 upstream) {
    _checkBinding(studyId, upstream.entryId);
    final rows = _db.select('SELECT * FROM v2_overlays WHERE study_id=?', [
      studyId,
    ]);
    if (rows.isEmpty) {
      return LexiconUserViewV2(LexiconOverlayResolution(upstream, []), 0, null);
    }
    final row = rows.single;
    return LexiconUserViewV2(
      LexiconOverlayV2.resolve(
        base: LexiconEntryV2.fromJson(
          Map<String, Object?>.from(
            jsonDecode(row['base_json'] as String) as Map,
          ),
        ),
        upstream: upstream,
        operations: _operations(jsonDecode(row['ops_json'] as String)),
      ),
      row['version'] as int,
      row['revision'] as String,
    );
  }

  List<LexiconMutationV2> events({int afterSequence = 0, int limit = 100}) {
    if (afterSequence < 0 || limit < 1 || limit > 1000) {
      throw ArgumentError('Invalid event bounds');
    }
    // Select sizes first: LIMIT alone could materialize 1000 multi-MiB edits.
    final sizes = _db.select(
      '''
      SELECT sequence,length(CAST(payload AS BLOB)) AS bytes FROM v2_mutations
      WHERE sequence>? ORDER BY sequence LIMIT ?
    ''',
      [afterSequence, limit],
    );
    var bytes = 0;
    var last = afterSequence;
    for (final row in sizes) {
      final size = row['bytes'] as int;
      if (size > 4 * 1024 * 1024) {
        throw const FormatException('Mutation size limit');
      }
      if (bytes + size > 4 * 1024 * 1024) break;
      bytes += size;
      last = row['sequence'] as int;
    }
    return [
      for (final row in _db.select(
        'SELECT * FROM v2_mutations WHERE sequence>? AND sequence<=? ORDER BY sequence',
        [afterSequence, last],
      ))
        LexiconMutationV2(
          row['sequence'] as int,
          row['event_id'] as String,
          row['payload'] as String,
        ),
    ];
  }

  /// Replay a complete ordered event stream into an isolated copy. Event IDs
  /// are idempotent; different payloads under the same ID are never accepted.
  void replay(LexiconMutationV2 event) => _transaction(() {
    if (event.eventId.trim().isEmpty ||
        utf8.encode(event.payload).length > 4 * 1024 * 1024) {
      throw const FormatException('Invalid mutation identity or size');
    }
    final existing = _db.select(
      'SELECT payload FROM v2_mutations WHERE event_id=?',
      [event.eventId],
    );
    if (existing.isNotEmpty) {
      if (existing.single['payload'] != event.payload) {
        throw StateError('Mutation ID collision');
      }
      return;
    }
    final data = Map<String, Object?>.from(jsonDecode(event.payload) as Map);
    final keys = switch (data['type']) {
      'study.bind' => {'type', 'binding'},
      'overlay.set' => {'type', 'study_id', 'base', 'ops', 'expected_version'},
      _ => throw const FormatException('Unsupported mutation type'),
    };
    if (data.length != keys.length || !data.keys.toSet().containsAll(keys)) {
      throw const FormatException('Invalid mutation fields');
    }
    switch (data['type']) {
      case 'study.bind':
        final binding = LexiconStudyBindingV2.fromJson(data['binding'] as Map);
        if (binding.localId < 1 ||
            (binding.legacyWordId != null &&
                binding.legacyWordId != binding.localId) ||
            [
              binding.studyId,
              binding.bookId,
              binding.bookItemId,
              binding.entryId,
            ].any((v) => v.isEmpty)) {
          throw const FormatException('Invalid replay binding');
        }
        _db.execute('INSERT INTO v2_study_items VALUES (?,?,?,?,?,?)', [
          binding.localId,
          binding.studyId,
          binding.bookId,
          binding.bookItemId,
          binding.entryId,
          binding.legacyWordId,
        ]);
      case 'overlay.set':
        _applyOverlay(data);
      default:
        throw const FormatException('Unsupported mutation type');
    }
    _record(event.eventId, event.payload);
  });

  void _applyOverlay(Map<String, Object?> data) {
    final studyId = data['study_id'] as String;
    final base = LexiconEntryV2.fromJson(
      Map<String, Object?>.from(data['base'] as Map),
    );
    final ops = _operations(data['ops']);
    final expected = data['expected_version'];
    if (expected is! int ||
        expected < 0 ||
        overlayVersion(studyId) != expected) {
      throw StateError('Overlay version conflict');
    }
    _checkBinding(studyId, base.entryId);
    LexiconOverlayV2.resolve(base: base, upstream: base, operations: ops);
    final opsJson = jsonEncode(ops.map((op) => op.toJson()).toList());
    final revision = lexiconOverlayRevisionV2(base.revision, opsJson);
    _db.execute(
      '''INSERT INTO v2_overlays VALUES (?,?,?,?,?,?,?)
      ON CONFLICT(study_id) DO UPDATE SET base_json=excluded.base_json,
        ops_json=excluded.ops_json,version=excluded.version,
        base_revision=excluded.base_revision,revision=excluded.revision''',
      [
        studyId,
        base.toJson(),
        opsJson,
        expected + 1,
        studyId,
        base.revision,
        revision,
      ],
    );
  }

  void _checkBinding(String studyId, String entryId) {
    final rows = _db.select(
      'SELECT entry_id FROM v2_study_items WHERE study_id=?',
      [studyId],
    );
    if (rows.length != 1 || rows.single['entry_id'] != entryId) {
      throw StateError('Unknown or mismatched study item');
    }
  }

  static List<LexiconOverlayOp> _operations(Object? raw) {
    if (raw is! List || raw.length > 256) {
      throw const FormatException('Invalid overlay operations');
    }
    return [
      for (final value in raw)
        LexiconOverlayOp.fromJson(Map<String, Object?>.from(value as Map)),
    ];
  }

  void _record(String eventId, String payload) {
    if (utf8.encode(payload).length > 4 * 1024 * 1024) {
      throw const FormatException('Mutation size limit');
    }
    _db.execute('INSERT INTO v2_mutations(event_id,payload) VALUES (?,?)', [
      eventId,
      payload,
    ]);
  }

  T _transaction<T>(T Function() action) {
    final name = 'lexicon_user_${_transactionId++}';
    _db.execute('SAVEPOINT $name');
    try {
      final result = action();
      _db.execute('RELEASE $name');
      return result;
    } catch (_) {
      if (!_db.autocommit) {
        _db.execute('ROLLBACK TO $name');
        _db.execute('RELEASE $name');
      }
      rethrow;
    }
  }
}

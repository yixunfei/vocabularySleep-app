import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../models/lexicon_entry_v2.dart';
import '../models/lexicon_package_manifest_v2.dart';
import '../models/lexicon_package_media_reference_v2.dart';
import '../models/lexicon_package_row_v2.dart';
import 'lexicon_payload_digest.dart';

class LexiconContentResponseLimitException extends FormatException {
  const LexiconContentResponseLimitException()
    : super('Lexical response size limit');
}

/// Opt-in native content reader. No application/user database is opened here.
/// Installation, overlays and study identities are separate responsibilities.
class LexiconContentRepositoryV2 {
  LexiconContentRepositoryV2._(
    this._db,
    this.bookId,
    this.itemCount,
    this._packedRows,
    this.hasPackageMedia,
  );

  final Database _db;
  final bool _packedRows;
  final String bookId;
  final int itemCount;
  final bool hasPackageMedia;

  static const _largePayloadBytes = 64 * 1024 * 1024;
  static const _auditCacheKiB = 8 * 1024;

  static Future<LexiconContentRepositoryV2> openPackage(
    String directory,
  ) async {
    final manifestFile = File(p.join(directory, 'manifest.json'));
    if (await manifestFile.length() > 4 * 1024 * 1024) {
      throw const FormatException('Manifest size limit');
    }
    final manifest = jsonDecode(await manifestFile.readAsString());
    final hasMedia =
        manifest is Map &&
        manifest['schema'] == LexiconPackageMediaReferenceV2.schema;
    if (manifest is! Map ||
        (!hasMedia && manifest['schema'] != 'pipeline.v2.0') ||
        manifest['release_allowed'] != false ||
        manifest['files'] is! List ||
        manifest['book'] is! Map ||
        manifest['items'] is! int ||
        manifest['entries'] is! int) {
      throw const FormatException('Unsupported content package');
    }
    final packedRows = LexiconPackageManifestV2.packedSqliteRows(manifest);
    final files = (manifest['files'] as List)
        .whereType<Map>()
        .where((f) => f['path'] == 'content.sqlite' && f['kind'] == 'sqlite')
        .toList();
    if (files.length != 1 ||
        files.single['bytes'] is! int ||
        files.single['sha256'] is! String) {
      throw const FormatException('Missing unique SQLite payload');
    }
    final file = File(p.join(directory, 'content.sqlite'));
    final payloadBytes = files.single['bytes'] as int;
    final hash = await lexiconPayloadSha256(file, payloadBytes);
    if (hash.toString() != files.single['sha256']) {
      throw const FormatException('Content payload integrity');
    }
    final db = sqlite3.open(file.path, mode: OpenMode.readOnly);
    try {
      final previousCache = payloadBytes >= _largePayloadBytes
          ? db.select('PRAGMA cache_size').single.values.single as int
          : null;
      if (previousCache != null) {
        // The full index audit revisits pages across a large payload.
        db.execute('PRAGMA cache_size=-$_auditCacheKiB');
      }
      if (db.select('PRAGMA integrity_check').single.values.single != 'ok' ||
          db.select('PRAGMA foreign_key_check').isNotEmpty) {
        throw const FormatException('Content database integrity');
      }
      final books = db.select('SELECT book_id,detail FROM books');
      if (books.length != 1 ||
          books.single['book_id'] != manifest['book']['book_id']) {
        throw const FormatException('Content book mismatch');
      }
      final book = jsonDecode(books.single['detail'] as String) as Map;
      for (final key in [
        'book_id',
        'revision',
        'source_language',
        'gloss_language',
      ]) {
        if (book[key] != manifest['book'][key]) {
          throw const FormatException('Content book metadata mismatch');
        }
      }
      for (final pair in [('entries', 'entries'), ('items', 'book_items')]) {
        if (db.select('SELECT count(*) AS n FROM ${pair.$2}').single['n'] !=
            manifest[pair.$1]) {
          throw const FormatException('Content count mismatch');
        }
      }
      if (db.select('''
        SELECT ordinal FROM book_items
        GROUP BY ordinal HAVING count(*)>1 OR typeof(ordinal)!='integer' OR ordinal<1
        LIMIT 1
      ''').isNotEmpty) {
        throw const FormatException('Ambiguous content ordering');
      }
      if (previousCache != null) {
        db.execute('PRAGMA cache_size=$previousCache');
        db.execute('PRAGMA shrink_memory');
      }
      return LexiconContentRepositoryV2._(
        db,
        books.single['book_id'] as String,
        manifest['items'] as int,
        packedRows,
        hasMedia,
      );
    } catch (_) {
      db.dispose();
      rethrow;
    }
  }

  List<LexiconItemSummaryV2> page({int afterOrdinal = 0, int limit = 60}) {
    if (limit < 1 || limit > 200 || afterOrdinal < 0) {
      throw ArgumentError('Invalid content page bounds');
    }
    final sizes = _db.select(
      '''
      SELECT length(CAST(e.lemma AS BLOB)) AS bytes
      FROM book_items i JOIN entries e ON e.entry_id=i.entry_id
      WHERE i.book_id=? AND i.ordinal>? ORDER BY i.ordinal,i.item_id LIMIT ?
    ''',
      [bookId, afterOrdinal, limit],
    );
    _checkResponseSize(sizes.map((row) => row['bytes'] as int));
    final rows = _db.select(
      '''
      SELECT i.item_id,i.ordinal,e.entry_id,e.revision,e.lemma,e.language
      FROM book_items i JOIN entries e ON e.entry_id=i.entry_id
      WHERE i.book_id=? AND i.ordinal>? ORDER BY i.ordinal,i.item_id LIMIT ?
    ''',
      [bookId, afterOrdinal, limit],
    );
    return [
      for (final row in rows)
        LexiconItemSummaryV2(
          itemId: row['item_id'] as String,
          entryId: row['entry_id'] as String,
          revision: row['revision'] as String,
          lemma: row['lemma'] as String,
          language: row['language'] as String,
          ordinal: row['ordinal'] as int,
        ),
    ];
  }

  LexiconEntryV2? detail(String entryId, {String? revision}) {
    final sizes = _db.select(
      'SELECT ${LexiconPackageRowV2.sizeProjection('detail')},'
      'length(CAST(lemma AS BLOB)) AS lemma_bytes '
      'FROM entries WHERE entry_id=?',
      [entryId],
    );
    if (sizes.isEmpty) return null;
    _checkResponseSize([_detailSize(sizes.single)]);
    return _readDetail(entryId, revision);
  }

  LexiconEntryV2? _readDetail(String entryId, String? revision) {
    final rows = _db.select(
      'SELECT * FROM entries WHERE entry_id=? AND (? IS NULL OR revision=?)',
      [entryId, revision, revision],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    final detail = Map<String, Object?>.from(
      LexiconPackageRowV2.decode(row['detail'], packed: _packedRows) as Map,
    );
    if (detail.keys.any(
      (key) => {'entry_id', 'revision', 'lemma', 'language'}.contains(key),
    )) {
      throw const FormatException('Duplicate lexical core fields');
    }
    return LexiconEntryV2.fromJson({
      ...detail,
      'entry_id': row['entry_id'],
      'revision': row['revision'],
      'lemma': row['lemma'],
      'language': row['language'],
    });
  }

  /// Preflight all payload lengths before decoding any batch detail. Missing or
  /// mismatched revisions remain null in the caller's original order.
  List<LexiconEntryV2?> details(List<LexiconEntryRefV2> references) {
    if (references.length > 60) {
      throw ArgumentError('Lexical batch count limit');
    }
    final sizes = <int>[];
    for (final ref in references) {
      final rows = _db.select(
        'SELECT ${LexiconPackageRowV2.sizeProjection('detail')},'
        'length(CAST(lemma AS BLOB)) AS lemma_bytes '
        'FROM entries WHERE entry_id=? AND revision=?',
        [ref.entryId, ref.revision],
      );
      sizes.add(rows.isEmpty ? 0 : _detailSize(rows.single));
    }
    _checkResponseSize(sizes);
    return [
      for (final ref in references) _readDetail(ref.entryId, ref.revision),
    ];
  }

  int _detailSize(Row row) =>
      LexiconPackageRowV2.decodedLength(row, packed: _packedRows) +
      (row['lemma_bytes'] as int);

  static void _checkResponseSize(Iterable<int> sizes) {
    var total = 0;
    for (final size in sizes) {
      if (size > 4 * 1024 * 1024) {
        throw const FormatException('Lexical record size limit');
      }
      total += size + 1024; // Bounded identities, keys and per-record envelope.
      if (total > 8 * 1024 * 1024) {
        throw const LexiconContentResponseLimitException();
      }
    }
  }

  Map<String, Object?> sourceReference({
    required String itemId,
    required String entryId,
    required int? ordinal,
  }) {
    final sizes = _db.select(
      'SELECT ${LexiconPackageRowV2.sizeProjection('source_ref')} FROM book_items '
      'WHERE item_id=? AND book_id=? AND entry_id=? '
      'AND (? IS NULL OR ordinal=?)',
      [itemId, bookId, entryId, ordinal, ordinal],
    );
    if (sizes.length != 1) {
      throw StateError('Missing or mismatched content item');
    }
    _checkResponseSize([
      LexiconPackageRowV2.decodedLength(sizes.single, packed: _packedRows),
    ]);
    final raw = _db.select(
      'SELECT source_ref FROM book_items WHERE item_id=?',
      [itemId],
    ).single['source_ref'];
    return Map<String, Object?>.from(
      LexiconPackageRowV2.decode(raw, packed: _packedRows) as Map,
    );
  }

  void dispose() => _db.dispose();
}

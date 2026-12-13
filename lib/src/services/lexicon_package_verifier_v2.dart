import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../models/lexicon_entry_v2.dart';
import '../models/lexicon_package_manifest_v2.dart';
import '../models/lexicon_package_media_reference_v2.dart';
import '../models/lexicon_package_row_v2.dart';
import '../models/lexicon_revision_v2.dart';
import '../repositories/lexicon_content_repository_v2.dart';

/// Expensive SQLite/JSON/gzip work stays off the application isolate.
class LexiconPackageVerifierV2 {
  static Future<LexiconPackageManifestV2> verify(String directory) =>
      Isolate.run(() => _verify(directory));

  /// Recheck the exact bytes of a package whose manifest identity and logical
  /// contents were already verified. The caller must pin the manifest digest.
  static Future<LexiconPackageManifestV2> verifyPayloads(
    String directory,
  ) async {
    final manifest = await LexiconPackageManifestV2.read(directory);
    for (final info in manifest.files) {
      final file = File(p.join(directory, info['path']! as String));
      await LexiconPackageManifestV2.requireFile(file.path);
      if (info['kind'] == 'media' &&
          !p.equals(file.absolute.path, await file.resolveSymbolicLinks())) {
        throw const FormatException('Package media link boundary');
      }
      var size = 0;
      final hash = await sha256
          .bind(
            file.openRead().map((chunk) {
              size += chunk.length;
              if (size > (info['bytes']! as int)) {
                throw const FormatException('Package payload size mismatch');
              }
              return chunk;
            }),
          )
          .first;
      if (size != info['bytes'] || hash.toString() != info['sha256']) {
        throw const FormatException('Package payload integrity');
      }
    }
    return manifest;
  }

  static Future<LexiconPackageManifestV2> _verify(String directory) async {
    final manifest = await verifyPayloads(directory);
    final db = sqlite3.open(
      p.join(directory, 'content.sqlite'),
      mode: OpenMode.readOnly,
    );
    try {
      // One read snapshot and one transaction for disk-backed temporary indexes,
      // instead of committing a temporary index insertion for every record.
      db.execute('BEGIN');
      final data = manifest.data;
      final packed = LexiconPackageManifestV2.packedSqliteRows(data);
      _prepare(db, data, packed);
      final reader = await LexiconContentRepositoryV2.openPackage(directory);
      reader.dispose();
      final totals = {'entries': 0, 'items': 0};
      final declaredMedia = manifest.mediaFiles
          .map((file) => file['path']! as String)
          .toSet();
      final outstandingMedia = {...declaredMedia};
      for (final info in manifest.files) {
        final kind = info['kind']! as String;
        if (kind == 'sqlite' || kind == 'media') continue;
        final sink = _RecordSink(info, (raw) {
          _checkRow(db, data, kind, raw, packed);
          if (kind == 'entries' && declaredMedia.isNotEmpty) {
            for (final ref in LexiconPackageMediaReferenceV2.references(
              raw as Map,
            )) {
              final path = LexiconPackageMediaReferenceV2.fromReference(
                ref,
              ).path;
              if (!declaredMedia.contains(path)) {
                throw const FormatException(
                  'Undeclared package media reference',
                );
              }
              outstandingMedia.remove(path);
            }
          }
        });
        final decoder = gzip.decoder.startChunkedConversion(sink);
        await for (final chunk in File(
          p.join(directory, info['path']! as String),
        ).openRead()) {
          decoder.add(chunk);
        }
        decoder.close();
        totals[kind] = totals[kind]! + sink.records;
      }
      for (final kind in totals.keys) {
        if (totals[kind] != data[kind]) {
          throw const FormatException('Package record count mismatch');
        }
      }
      if (outstandingMedia.isNotEmpty) {
        throw const FormatException('Unreferenced package media payload');
      }
      db.execute('COMMIT');
      return manifest;
    } finally {
      db.dispose();
    }
  }

  static void _prepare(
    Database db,
    Map<String, dynamic> manifest,
    bool packed,
  ) {
    db.execute('PRAGMA trusted_schema=OFF');
    db.execute('PRAGMA temp_store=FILE');
    if (db.select(
      '''SELECT 1 FROM book_items i
      LEFT JOIN entries e ON e.entry_id=i.entry_id WHERE e.entry_id IS NULL LIMIT 1''',
    ).isNotEmpty) {
      throw const FormatException('Package dangling lexical reference');
    }
    for (final pair in [
      ('entries', 'detail'),
      ('books', 'detail'),
      ('book_items', 'source_ref'),
    ]) {
      final invalidType = packed && pair.$1 != 'books'
          ? "NOT IN ('text','blob')"
          : "!= 'text'";
      if (db.select(
        'SELECT 1 FROM ${pair.$1} WHERE '
        'typeof(${pair.$2}) $invalidType '
        'OR length(CAST(${pair.$2} AS BLOB))>? LIMIT 1',
        [LexiconPackageManifestV2.rowLimit],
      ).isNotEmpty) {
        throw const FormatException('Package database JSON size or type');
      }
    }
    final book = jsonDecode(
      db.select('SELECT detail FROM books').single['detail'] as String,
    );
    if (!_equal(book, manifest['book'])) {
      throw const FormatException('Package book parity');
    }
    // Disk-backed temporary tables keep duplicate detection out of a large Dart set.
    for (final kind in ['entries', 'items']) {
      db.execute('CREATE TEMP TABLE checked_$kind(identity TEXT PRIMARY KEY)');
    }
  }

  static void _checkRow(
    Database db,
    Map<String, dynamic> manifest,
    String kind,
    Object? raw,
    bool packed,
  ) {
    if (raw is! Map<String, dynamic>) {
      throw const FormatException('Invalid package JSON record');
    }
    final String id;
    final Map<String, Object?> expected;
    if (kind == 'entries') {
      final entry = LexiconEntryV2.fromJson(raw);
      if (entry.revision != lexiconContentRevisionV2(raw)) {
        throw const FormatException('Package lexical revision mismatch');
      }
      id = entry.entryId;
      final rows = db.select('SELECT * FROM entries WHERE entry_id=?', [id]);
      if (rows.length != 1) {
        throw const FormatException('Missing package entry');
      }
      final row = rows.single;
      final detail = LexiconPackageRowV2.decode(row['detail'], packed: packed);
      if (detail is! Map<String, dynamic> ||
          detail.keys.any(
            {'entry_id', 'revision', 'lemma', 'language'}.contains,
          )) {
        throw const FormatException('Invalid package entry detail');
      }
      expected = {
        ...detail,
        for (final key in ['entry_id', 'revision', 'lemma', 'language'])
          key: row[key],
      };
    } else {
      LexiconPackageManifestV2.fields(raw, {
        'item_id',
        'book_id',
        'entry_id',
        'ordinal',
        'source_ref',
      });
      for (final key in ['item_id', 'book_id', 'entry_id']) {
        LexiconPackageManifestV2.identity(raw[key]);
      }
      LexiconPackageManifestV2.integer(raw['ordinal'], 1);
      LexiconPackageManifestV2.sourceRef(
        raw['source_ref'],
        manifest['source'] as Map,
      );
      if (raw['book_id'] != manifest['book']['book_id']) {
        throw const FormatException('Package book reference mismatch');
      }
      id = raw['item_id'] as String;
      final rows = db.select('SELECT * FROM book_items WHERE item_id=?', [id]);
      if (rows.length != 1) throw const FormatException('Missing package item');
      expected = {
        ...rows.single,
        'source_ref': LexiconPackageRowV2.decode(
          rows.single['source_ref'],
          packed: packed,
        ),
      };
    }
    if (!_equal(raw, expected)) {
      throw const FormatException('Package SQLite/JSONL parity');
    }
    try {
      db.execute('INSERT INTO checked_$kind VALUES (?)', [id]);
    } on SqliteException {
      throw const FormatException('Duplicate package record');
    }
  }

  static bool _equal(Object? a, Object? b) {
    if (a is Map && b is Map) {
      return a.length == b.length &&
          a.keys.every((k) => b.containsKey(k) && _equal(a[k], b[k]));
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_equal(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
  }
}

class _RecordSink implements Sink<List<int>> {
  _RecordSink(this.info, this.check);
  final Map<String, Object?> info;
  final void Function(Object?) check;
  final BytesBuilder _line = BytesBuilder(copy: false);
  int bytes = 0;
  int records = 0;

  @override
  void add(List<int> data) {
    bytes += data.length;
    if (bytes > (info['uncompressed_bytes']! as int)) {
      throw const FormatException('Package decompression limit');
    }
    var start = 0;
    for (var index = 0; index < data.length; index++) {
      if (data[index] == 10) {
        _append(data.sublist(start, index + 1));
        _record();
        start = index + 1;
      }
    }
    _append(data.sublist(start));
  }

  void _append(List<int> data) {
    if (_line.length + data.length > LexiconPackageManifestV2.rowLimit) {
      throw const FormatException('Package JSON row size limit');
    }
    _line.add(data);
  }

  void _record() {
    records++;
    if (records > (info['records']! as int)) {
      throw const FormatException('Package chunk record limit');
    }
    check(jsonDecode(utf8.decode(_line.takeBytes())));
  }

  @override
  void close() {
    if (_line.isNotEmpty) _record();
    if (records != info['records'] || bytes != info['uncompressed_bytes']) {
      throw const FormatException('Package chunk totals mismatch');
    }
  }
}

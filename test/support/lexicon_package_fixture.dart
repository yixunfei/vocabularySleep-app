import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';

/// Synthetic input with the same envelope/SQLite layout as the offline builder.
class LexiconPackageFixture {
  LexiconPackageFixture._(this.root, this.manifest, this.entries, this.items);
  final Directory root;
  final Map<String, dynamic> manifest;
  final List<Map<String, dynamic>> entries;
  final List<Map<String, dynamic>> items;
  static const bookId = '22222222-2222-4222-8222-222222222222';
  static const entryId = '11111111-1111-4111-8111-111111111111';
  static const itemId = '33333333-3333-4333-8333-333333333333';
  static final revision = List.filled(64, 'a').join();

  static Future<LexiconPackageFixture> create(
    String path, {
    String lemma = 'gift',
    String gloss = '礼物',
    String sourceLanguage = 'en',
    int occurrences = 1,
    String sourceBookId = bookId,
  }) async {
    final root = await Directory(path).create();
    final source = {
      'source_id': 'fixture',
      'sha256': revision,
      'name': 'fixture.json',
      'license_status': 'unresolved',
      'metadata': <String, Object?>{},
    };
    final book = {
      'book_id': sourceBookId,
      'revision': revision,
      'source_language': sourceLanguage,
      'gloss_language': 'zh',
    };
    final entries = <Map<String, dynamic>>[
      {
        'entry_id': entryId,
        'revision': revision,
        'lemma': lemma,
        'language': sourceLanguage,
        'senses': [
          {
            'glosses': [
              {'language': 'zh', 'text': gloss},
            ],
          },
        ],
        'extensions': {
          'source': {'nothing': null, 'enabled': false, 'count': 0},
        },
      },
    ];
    entries.single['revision'] = lexiconContentRevisionV2(entries.single);
    final items = <Map<String, dynamic>>[
      for (var ordinal = 1; ordinal <= occurrences; ordinal++)
        {
          'item_id': ordinal == 1
              ? itemId
              : '44444444-4444-4444-8444-${ordinal.toString().padLeft(12, '0')}',
          'book_id': sourceBookId,
          'entry_id': entryId,
          'ordinal': ordinal,
          'source_ref': {
            'source_id': 'fixture',
            'sha256': revision,
            'location': '/${ordinal - 1}',
          },
        },
    ];
    final fixture = LexiconPackageFixture._(
      root,
      {
        'schema': 'pipeline.v2.0',
        'tool_version': '0.2.0',
        'source': source,
        'book': book,
        'entries': 1,
        'items': items.length,
        'release_allowed': false,
        'chunk_target': 2 * 1024 * 1024,
        'files': <Map<String, dynamic>>[],
      },
      entries,
      items,
    );
    final db = sqlite3.open(p.join(root.path, 'content.sqlite'));
    try {
      db.execute('''
        PRAGMA foreign_keys=ON;
        CREATE TABLE entries(entry_id TEXT PRIMARY KEY,revision TEXT NOT NULL,lemma TEXT NOT NULL,language TEXT NOT NULL,detail TEXT NOT NULL);
        CREATE TABLE books(book_id TEXT PRIMARY KEY,detail TEXT NOT NULL);
        CREATE TABLE book_items(item_id TEXT PRIMARY KEY,book_id TEXT NOT NULL REFERENCES books(book_id),entry_id TEXT NOT NULL REFERENCES entries(entry_id),ordinal INTEGER NOT NULL,source_ref TEXT NOT NULL);
        CREATE INDEX book_order ON book_items(book_id,ordinal);
      ''');
      db.execute('INSERT INTO books VALUES (?,?)', [
        sourceBookId,
        jsonEncode(book),
      ]);
      final e = entries.single;
      db.execute('INSERT INTO entries VALUES (?,?,?,?,?)', [
        entryId,
        entries.single['revision'],
        lemma,
        sourceLanguage,
        jsonEncode({
          for (final key in ['senses', 'extensions']) key: e[key],
        }),
      ]);
      for (final item in items) {
        db.execute('INSERT INTO book_items VALUES (?,?,?,?,?)', [
          item['item_id'],
          sourceBookId,
          entryId,
          item['ordinal'],
          jsonEncode(item['source_ref']),
        ]);
      }
    } finally {
      db.dispose();
    }
    await fixture.writeShard('entries', entries);
    await fixture.writeShard('items', items);
    await fixture.resignDatabase();
    return fixture;
  }

  Future<void> saveManifest() => File(
    p.join(root.path, 'manifest.json'),
  ).writeAsString(jsonEncode(manifest));

  Future<void> writeShard(
    String kind,
    List<Map<String, dynamic>> rows, {
    String? name,
    List<int>? raw,
  }) async {
    final filename = name ?? '$kind-00000.jsonl.gz';
    final bytes = raw ?? utf8.encode('${rows.map(jsonEncode).join('\n')}\n');
    final compressed = gzip.encode(bytes);
    await File(p.join(root.path, filename)).writeAsBytes(compressed);
    _setFile({
      'path': filename,
      'kind': kind,
      'bytes': compressed.length,
      'sha256': sha256.convert(compressed).toString(),
      'records': rows.length,
      'uncompressed_bytes': bytes.length,
    });
    await saveManifest();
  }

  Future<void> resignDatabase() async {
    final bytes = await File(p.join(root.path, 'content.sqlite')).readAsBytes();
    _setFile({
      'path': 'content.sqlite',
      'kind': 'sqlite',
      'bytes': bytes.length,
      'sha256': sha256.convert(bytes).toString(),
    });
    await saveManifest();
  }

  void _setFile(Map<String, dynamic> value) {
    final files = manifest['files'] as List;
    files.removeWhere((f) => f['path'] == value['path']);
    files.add(value);
  }
}

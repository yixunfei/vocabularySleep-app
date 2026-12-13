import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_content_repository_v2.dart';

void main() {
  const eid = '11111111-1111-4111-8111-111111111111';
  final revision = List.filled(64, 'a').join();
  late Directory root;
  late File manifestFile;
  late Map<String, Object?> content;
  late Map<String, Object?> manifest;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lexicon-v2-');
    manifestFile = File('${root.path}/manifest.json');
    content = {
      'senses': [
        {
          'pos': 'noun',
          'glosses': [
            {'language': 'zh', 'text': '礼物'},
            {'language': 'fr', 'text': 'cadeau'},
          ],
          'extensions': {'source': null},
        },
      ],
      'pronunciations': [
        {'ipa': '/ɡɪft/', 'accent': 'en-GB'},
      ],
      'examples': [
        {'text': 'A gift.', 'language': 'en'},
      ],
      'extensions': {
        'source': {
          'fields': [
            {
              'key': 'custom',
              'value': [false, 0, null, ''],
              'style': {'color': '#abc'},
              'media': [
                {'source': 'asset:test'},
              ],
            },
          ],
        },
      },
    };
    final db = sqlite3.open('${root.path}/content.sqlite');
    db.execute('''
      PRAGMA foreign_keys=ON;
      CREATE TABLE entries(entry_id TEXT PRIMARY KEY,revision TEXT,lemma TEXT,language TEXT,detail TEXT);
      CREATE TABLE books(book_id TEXT PRIMARY KEY,detail TEXT);
      CREATE TABLE book_items(item_id TEXT PRIMARY KEY,book_id TEXT REFERENCES books(book_id),entry_id TEXT REFERENCES entries(entry_id),ordinal INTEGER);
      CREATE INDEX book_order ON book_items(book_id,ordinal);
    ''');
    final book = {
      'book_id': 'book',
      'revision': revision,
      'source_language': 'en',
      'gloss_language': 'zh',
    };
    db.execute('INSERT INTO books VALUES (?,?)', ['book', jsonEncode(book)]);
    db.execute('INSERT INTO entries VALUES (?,?,?,?,?)', [
      eid,
      revision,
      'gift',
      'en',
      jsonEncode(content),
    ]);
    db.execute('INSERT INTO book_items VALUES (?,?,?,?)', [
      'first',
      'book',
      eid,
      1,
    ]);
    db.execute('INSERT INTO book_items VALUES (?,?,?,?)', [
      'repeat',
      'book',
      eid,
      3,
    ]);
    db.dispose();
    final bytes = await File('${root.path}/content.sqlite').readAsBytes();
    manifest = {
      'schema': 'pipeline.v2.0',
      'release_allowed': false,
      'book': book,
      'entries': 1,
      'items': 2,
      'files': [
        {
          'path': 'content.sqlite',
          'kind': 'sqlite',
          'bytes': bytes.length,
          'sha256': sha256.convert(bytes).toString(),
        },
      ],
    };
    await manifestFile.writeAsString(jsonEncode(manifest));
  });

  tearDown(() async => root.delete(recursive: true));

  test(
    'keeps arrangements separate and hydrates lossless language content',
    () async {
      final repo = await LexiconContentRepositoryV2.openPackage(root.path);
      try {
        final first = repo.page(limit: 1).single;
        final second = repo.page(afterOrdinal: first.ordinal).single;
        expect(first.entryId, second.entryId);
        expect(first.itemId, isNot(second.itemId));
        expect(repo.itemCount, 2);
        final entry = repo.detail(first.entryId, revision: first.revision)!;
        expect(entry.glossesFor('zh'), ['礼物']);
        expect(entry.glossesFor('fr'), ['cadeau']);
        expect(entry.glossesFor('ja'), isEmpty);
        expect(entry.data['extensions'], content['extensions']);
        expect(entry.data['pronunciations'], content['pronunciations']);
        expect(entry.data['examples'], content['examples']);
        expect(repo.detail(eid, revision: 'stale'), isNull);
        expect(repo.detail('missing'), isNull);
        expect(() => repo.page(limit: 201), throwsArgumentError);
        expect(() => entry.data['lemma'] = 'changed', throwsUnsupportedError);
        final senses = entry.data['senses']! as List;
        expect(
          () => (senses.first as Map)['pos'] = 'changed',
          throwsUnsupportedError,
        );
      } finally {
        repo.dispose();
      }
    },
  );

  test('refuses corruption before opening content', () async {
    await File('${root.path}/content.sqlite').writeAsBytes([1, 2, 3]);
    await expectLater(
      LexiconContentRepositoryV2.openPackage(root.path),
      throwsFormatException,
    );
  });

  test('refuses an altered payload of the declared length', () async {
    final file = File('${root.path}/content.sqlite');
    final bytes = await file.readAsBytes();
    bytes[bytes.length - 1] ^= 1;
    await file.writeAsBytes(bytes);
    await expectLater(
      LexiconContentRepositoryV2.openPackage(root.path),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'Content payload integrity',
        ),
      ),
    );
  });

  test('refuses incompatible schema and count mismatch', () async {
    manifest['schema'] = 'pipeline.v3';
    await manifestFile.writeAsString(jsonEncode(manifest));
    await expectLater(
      LexiconContentRepositoryV2.openPackage(root.path),
      throwsFormatException,
    );
    manifest['schema'] = 'pipeline.v2.0';
    manifest['items'] = 1;
    await manifestFile.writeAsString(jsonEncode(manifest));
    await expectLater(
      LexiconContentRepositoryV2.openPackage(root.path),
      throwsFormatException,
    );
  });

  test('rejects malformed senses and deep extension trees', () {
    final entry = {
      'entry_id': eid,
      'revision': revision,
      'lemma': 'gift',
      'language': 'en',
      ...content,
    };
    expect(
      () => LexiconEntryV2.fromJson({...entry, 'senses': []}),
      throwsFormatException,
    );
    Object? deep;
    for (var n = 0; n < 35; n++) {
      deep = {'nested': deep};
    }
    expect(
      () => LexiconEntryV2.fromJson({...entry, 'extensions': deep}),
      throwsFormatException,
    );
  });

  test('rejects duplicate ordinal even with a recomputed file hash', () async {
    final file = File('${root.path}/content.sqlite');
    final db = sqlite3.open(file.path);
    db.execute('UPDATE book_items SET ordinal=1');
    db.dispose();
    final bytes = await file.readAsBytes();
    final info = (manifest['files']! as List).single as Map;
    info['bytes'] = bytes.length;
    info['sha256'] = sha256.convert(bytes).toString();
    await manifestFile.writeAsString(jsonEncode(manifest));
    await expectLater(
      LexiconContentRepositoryV2.openPackage(root.path),
      throwsFormatException,
    );
  });

  test(
    'bounds detail decoding even when the database checksum matches',
    () async {
      final file = File('${root.path}/content.sqlite');
      final db = sqlite3.open(file.path);
      db.execute('UPDATE entries SET detail=?', [
        jsonEncode({
          ...content,
          'extensions': {'large': 'x' * (4 * 1024 * 1024)},
        }),
      ]);
      db.dispose();
      final bytes = await file.readAsBytes();
      final info = (manifest['files']! as List).single as Map;
      info['bytes'] = bytes.length;
      info['sha256'] = sha256.convert(bytes).toString();
      await manifestFile.writeAsString(jsonEncode(manifest));
      final repo = await LexiconContentRepositoryV2.openPackage(root.path);
      try {
        expect(() => repo.detail(eid), throwsFormatException);
      } finally {
        repo.dispose();
      }
    },
  );

  final real = Directory(
    'build/wordbook_pipeline_631/new_concept_occurrences_package',
  );
  test(
    'reads real Python package including all 908 occurrences',
    () async {
      final file = File('${real.path}/content.sqlite');
      final before = await sha256.bind(file.openRead()).first;
      final repo = await LexiconContentRepositoryV2.openPackage(real.path);
      try {
        final ids = <String>{};
        final entries = <String>{};
        var cursor = 0;
        while (true) {
          final page = repo.page(afterOrdinal: cursor);
          if (page.isEmpty) break;
          for (final item in page) {
            expect(ids.add(item.itemId), isTrue);
            entries.add(item.entryId);
            expect(
              repo.detail(item.entryId, revision: item.revision),
              isNotNull,
            );
          }
          cursor = page.last.ordinal;
        }
        expect(ids.length, 908);
        expect(entries.length, 870);
      } finally {
        repo.dispose();
      }
      expect(await sha256.bind(file.openRead()).first, before);
    },
    skip: !real.existsSync()
        ? 'Requires isolated PLAN_631 real package'
        : false,
  );
}

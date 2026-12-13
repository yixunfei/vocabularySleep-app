import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_package_manifest_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_package_installer_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_package_verifier_v2.dart';

import 'support/lexicon_package_fixture.dart';

void main() {
  const bookId = LexiconPackageFixture.bookId;
  const entryId = LexiconPackageFixture.entryId;
  late Directory root;
  late LexiconPackageFixture first;
  late Database db;
  late LexiconPackageInstallerV2 installer;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lexicon-install-');
    first = await LexiconPackageFixture.create(p.join(root.path, 'source'));
    db = sqlite3.open(p.join(root.path, 'isolated.sqlite'));
    db.execute('PRAGMA foreign_keys=ON');
    db.execute('CREATE TABLE unrelated(value TEXT)');
    db.execute("INSERT INTO unrelated VALUES ('preserved')");
    installer = await LexiconPackageInstallerV2.open(
      db,
      p.join(root.path, 'content'),
    );
  });
  tearDown(() async {
    db.dispose();
    await root.delete(recursive: true);
  });

  test(
    'publishes immutable versions, pins readers, reopens and retains old content',
    () async {
      final sourceHash = sha256.convert(
        await File(p.join(first.root.path, 'content.sqlite')).readAsBytes(),
      );
      final a = await installer.install(first.root.path, expectedGeneration: 0);
      final reader = await a.open();
      final second = await LexiconPackageFixture.create(
        p.join(root.path, 'second'),
        lemma: 'present',
      );
      final b = await installer.install(
        second.root.path,
        expectedGeneration: 1,
      );
      final nextReader = await b.open();
      try {
        expect(a.packageId, isNot(b.packageId));
        expect(reader.detail(entryId)!.lemma, 'gift');
        expect(nextReader.detail(entryId)!.lemma, 'present');
        expect(await Directory(a.directory).exists(), isTrue);
        expect(await Directory(b.directory).exists(), isTrue);
        db.dispose();
        db = sqlite3.open(p.join(root.path, 'isolated.sqlite'));
        db.execute('PRAGMA foreign_keys=ON');
        installer = await LexiconPackageInstallerV2.open(
          db,
          p.join(root.path, 'content'),
        );
        expect(installer.active(bookId)!.packageId, b.packageId);
        final pinnedReader = await installer
            .retained(bookId, a.packageId)
            .open();
        try {
          expect(pinnedReader.detail(entryId)!.lemma, 'gift');
          expect(installer.active(bookId)!.packageId, b.packageId);
          expect(installer.active(bookId)!.generation, 2);
          expect(() => installer.retained(bookId, '0' * 64), throwsStateError);
        } finally {
          pinnedReader.dispose();
        }
        final restored = await installer.selectRetained(
          bookId,
          a.packageId,
          expectedGeneration: 2,
        );
        expect(restored.generation, 3);
        expect(
          db.select('SELECT * FROM unrelated').single['value'],
          'preserved',
        );
        expect(
          sha256.convert(
            await File(p.join(first.root.path, 'content.sqlite')).readAsBytes(),
          ),
          sourceHash,
        );
      } finally {
        reader.dispose();
        nextReader.dispose();
      }
    },
  );

  test('rejects corrupted gzip without changing the active version', () async {
    final active = await installer.install(
      first.root.path,
      expectedGeneration: 0,
    );
    await File(
      p.join(first.root.path, 'entries-00000.jsonl.gz'),
    ).writeAsBytes([1, 2, 3]);
    await expectLater(
      installer.install(first.root.path, expectedGeneration: 1),
      throwsFormatException,
    );
    expect(installer.active(bookId)!.packageId, active.packageId);
    expect(installer.active(bookId)!.generation, 1);
    expect(
      db.select('SELECT count(*) AS n FROM v2_content_packages').single['n'],
      1,
    );
  });

  test(
    'packed rows require the codec and exact size before activation',
    () async {
      final original = await installer.install(
        first.root.path,
        expectedGeneration: 0,
      );
      final packed = await LexiconPackageFixture.create(
        p.join(root.path, 'packed'),
        occurrences: 2,
      );
      final content = sqlite3.open(p.join(packed.root.path, 'content.sqlite'));
      try {
        final detail =
            content.select('SELECT detail FROM entries').single['detail']
                as String;
        final items = content.select(
          'SELECT item_id,source_ref FROM book_items',
        );
        for (final item in items) {
          content.execute(
            'UPDATE book_items SET source_ref=? WHERE item_id=?',
            [_packed(item['source_ref'] as String), item['item_id']],
          );
        }
        content.execute('UPDATE entries SET detail=?', [_packed(detail)]);
        await packed.resignDatabase();
        await expectLater(
          installer.install(packed.root.path, expectedGeneration: 1),
          throwsFormatException,
        );
        packed.manifest['sqlite_row_codec'] = 'zlib-v1';
        content.execute('UPDATE entries SET detail=?', [
          _packed(detail, declaredLength: utf8.encode(detail).length - 1),
        ]);
        await packed.resignDatabase();
        await expectLater(
          installer.install(packed.root.path, expectedGeneration: 1),
          throwsFormatException,
        );
        final framed = _packed(detail);
        content.execute('UPDATE entries SET detail=?', [
          Uint8List.sublistView(framed, 0, framed.length - 4),
        ]);
        await packed.resignDatabase();
        await expectLater(
          installer.install(packed.root.path, expectedGeneration: 1),
          throwsFormatException,
        );
        expect(installer.active(bookId)!.packageId, original.packageId);
        content.execute('UPDATE entries SET detail=?', [_packed(detail)]);
        await packed.resignDatabase();
      } finally {
        content.dispose();
      }
      final selection = await installer.install(
        packed.root.path,
        expectedGeneration: 1,
      );
      final reader = await selection.open();
      try {
        expect(reader.detail(entryId)!.data, packed.entries.single);
        final page = reader.page();
        expect(page.map((row) => row.entryId), [entryId, entryId]);
        for (final (index, item) in page.indexed) {
          expect(
            reader.sourceReference(
              itemId: item.itemId,
              entryId: item.entryId,
              ordinal: item.ordinal,
            ),
            packed.items[index]['source_ref'],
          );
        }
      } finally {
        reader.dispose();
      }
    },
  );

  test('rejects independently rehashed SQLite/JSONL divergence', () async {
    final content = sqlite3.open(p.join(first.root.path, 'content.sqlite'));
    content.execute("UPDATE entries SET lemma='changed'");
    content.dispose();
    await first.resignDatabase();
    await expectLater(
      installer.install(first.root.path, expectedGeneration: 0),
      throwsFormatException,
    );
    expect(installer.active(bookId), isNull);
  });

  test('rejects duplicate records across separately valid shards', () async {
    await first.writeShard(
      'entries',
      first.entries,
      name: 'entries-00001.jsonl.gz',
    );
    await expectLater(
      LexiconPackageVerifierV2.verify(first.root.path),
      throwsFormatException,
    );
  });

  test(
    'rejects rehashed malformed gzip and oversized SQLite book metadata',
    () async {
      final shard = File(p.join(first.root.path, 'entries-00000.jsonl.gz'));
      final bytes = [1, 2, 3];
      await shard.writeAsBytes(bytes);
      final info = (first.manifest['files'] as List).firstWhere(
        (f) => f['kind'] == 'entries',
      );
      info['bytes'] = bytes.length;
      info['sha256'] = sha256.convert(bytes).toString();
      await first.saveManifest();
      await expectLater(
        LexiconPackageVerifierV2.verify(first.root.path),
        throwsFormatException,
      );
      await first.writeShard('entries', first.entries);
      final content = sqlite3.open(p.join(first.root.path, 'content.sqlite'));
      content.execute('UPDATE books SET detail=?', [
        'x' * (LexiconPackageManifestV2.rowLimit + 1),
      ]);
      content.dispose();
      await first.resignDatabase();
      await expectLater(
        LexiconPackageVerifierV2.verify(first.root.path),
        throwsFormatException,
      );
    },
  );

  test('refuses linked source payloads before copying', () async {
    final path = p.join(first.root.path, 'entries-00000.jsonl.gz');
    final original = await File(path).rename('$path.original');
    try {
      await Link(path).create(original.path);
    } on FileSystemException catch (error) {
      markTestSkipped(
        'Host cannot create file symbolic links: ${error.osError?.errorCode}',
      );
      return;
    }
    await expectLater(
      installer.install(first.root.path, expectedGeneration: 0),
      throwsFormatException,
    );
    expect(installer.active(bookId), isNull);
  });

  test(
    'rejects stale lexical revision even when gzip and SQLite agree',
    () async {
      first.entries.single['lemma'] = 'changed';
      final content = sqlite3.open(p.join(first.root.path, 'content.sqlite'));
      content.execute("UPDATE entries SET lemma='changed'");
      content.dispose();
      await first.writeShard('entries', first.entries);
      await first.resignDatabase();
      await expectLater(
        LexiconPackageVerifierV2.verify(first.root.path),
        throwsFormatException,
      );
    },
  );

  test(
    'rejects source provenance drift even with matching SQLite and gzip',
    () async {
      (first.items.single['source_ref'] as Map)['sha256'] = List.filled(
        64,
        'b',
      ).join();
      final content = sqlite3.open(p.join(first.root.path, 'content.sqlite'));
      content.execute('UPDATE book_items SET source_ref=?', [
        jsonEncode(first.items.single['source_ref']),
      ]);
      content.dispose();
      await first.writeShard('items', first.items);
      await first.resignDatabase();
      await expectLater(
        LexiconPackageVerifierV2.verify(first.root.path),
        throwsFormatException,
      );
    },
  );

  test('bounds decompression before trusting declared raw bytes', () async {
    await first.writeShard(
      'entries',
      first.entries,
      raw: List.filled(7 * 1024 * 1024, 32),
    );
    final file = (first.manifest['files'] as List).firstWhere(
      (f) => f['kind'] == 'entries',
    );
    file['uncompressed_bytes'] = 100;
    await first.saveManifest();
    await expectLater(
      LexiconPackageVerifierV2.verify(first.root.path),
      throwsFormatException,
    );
  });

  test('rejects a single oversized JSONL row within the chunk quota', () async {
    first.entries.single['extensions'] = {
      'large': 'x' * LexiconPackageManifestV2.rowLimit,
    };
    await first.writeShard('entries', first.entries);
    await expectLater(
      LexiconPackageVerifierV2.verify(first.root.path),
      throwsFormatException,
    );
  });

  test(
    'rejects unsafe paths, unknown fields, duplicate files and missing database',
    () async {
      final original = jsonEncode(first.manifest);
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (m) => (m['files'] as List).first['path'] = '../escape.gz',
        (m) => (m['files'] as List).first['path'] =
            'entries-00000.jsonl.gz:stream',
        (m) => m['unknown'] = true,
        (m) => (m['files'] as List).add((m['files'] as List).first),
        (m) => (m['files'] as List).removeWhere((f) => f['kind'] == 'sqlite'),
      ]) {
        final changed = jsonDecode(original) as Map<String, dynamic>;
        mutate(changed);
        await File(
          p.join(first.root.path, 'manifest.json'),
        ).writeAsString(jsonEncode(changed));
        await expectLater(
          installer.install(first.root.path, expectedGeneration: 0),
          throwsFormatException,
        );
      }
      expect(installer.active(bookId), isNull);
      expect(await File(p.join(root.path, 'escape.gz')).exists(), isFalse);
    },
  );

  test(
    'activation fault rolls back both registry rows and retry recovers the published directory',
    () async {
      db.execute(
        "CREATE TRIGGER fail_activate BEFORE INSERT ON v2_active_content BEGIN SELECT RAISE(ABORT,'fault'); END",
      );
      await expectLater(
        installer.install(first.root.path, expectedGeneration: 0),
        throwsA(isA<SqliteException>()),
      );
      expect(installer.active(bookId), isNull);
      expect(db.select('SELECT * FROM v2_content_packages'), isEmpty);
      final dirs = await Directory(
        p.join(installer.root, 'versions', bookId),
      ).list().toList();
      expect(dirs, hasLength(1));
      db.execute('DROP TRIGGER fail_activate');
      final installed = await installer.install(
        first.root.path,
        expectedGeneration: 0,
      );
      expect(installed.directory, dirs.single.path);
      expect(installed.generation, 1);
    },
  );

  test(
    'concurrent installers admit one generation and preserve both complete versions',
    () async {
      final db2 = sqlite3.open(p.join(root.path, 'isolated.sqlite'));
      db2.execute('PRAGMA foreign_keys=ON');
      try {
        final other = await LexiconPackageInstallerV2.open(db2, installer.root);
        final second = await LexiconPackageFixture.create(
          p.join(root.path, 'second'),
          lemma: 'present',
        );
        Future<Object> attempt(
          Future<LexiconContentSelectionV2> operation,
        ) async {
          try {
            return await operation;
          } catch (error) {
            return error;
          }
        }

        final results = await Future.wait([
          attempt(installer.install(first.root.path, expectedGeneration: 0)),
          attempt(other.install(second.root.path, expectedGeneration: 0)),
        ]);
        expect(results.whereType<LexiconContentSelectionV2>(), hasLength(1));
        expect(results.whereType<StateError>(), hasLength(1));
        expect(installer.active(bookId)!.generation, 1);
        expect(
          await Directory(
            p.join(installer.root, 'versions', bookId),
          ).list().length,
          2,
        );
      } finally {
        db2.dispose();
      }
    },
  );

  test(
    'generation protects an A to B to A change from stale activation',
    () async {
      final a = await installer.install(first.root.path, expectedGeneration: 0);
      final second = await LexiconPackageFixture.create(
        p.join(root.path, 'second'),
        lemma: 'present',
      );
      final b = await installer.install(
        second.root.path,
        expectedGeneration: 1,
      );
      await installer.selectRetained(
        bookId,
        a.packageId,
        expectedGeneration: 2,
      );
      await expectLater(
        installer.selectRetained(bookId, b.packageId, expectedGeneration: 1),
        throwsStateError,
      );
      expect(installer.active(bookId)!.generation, 3);
    },
  );

  test(
    'refuses root rebinding, outer transactions and inactive foreign keys',
    () async {
      await expectLater(
        LexiconPackageInstallerV2.open(db, p.join(root.path, 'elsewhere')),
        throwsStateError,
      );
      db.execute('BEGIN');
      await expectLater(
        installer.install(first.root.path, expectedGeneration: 0),
        throwsStateError,
      );
      db.execute('ROLLBACK');
      db.execute('PRAGMA foreign_keys=OFF');
      await expectLater(
        installer.install(first.root.path, expectedGeneration: 0),
        throwsStateError,
      );
    },
  );

  test(
    'selected handle rejects a manifest replaced under its hash directory',
    () async {
      final a = await installer.install(first.root.path, expectedGeneration: 0);
      final file = File(p.join(a.directory, 'manifest.json'));
      final changed = jsonDecode(await file.readAsString()) as Map;
      changed['tool_version'] = 'changed';
      await file.writeAsString(jsonEncode(changed));
      await expectLater(a.open(), throwsFormatException);
      await expectLater(
        installer.selectRetained(bookId, a.packageId, expectedGeneration: 1),
        throwsFormatException,
      );
    },
  );

  final actual = Directory(
    'build/wordbook_pipeline_631/new_concept_occurrences_package',
  );
  test(
    'installs the real Python package with all 908 occurrences intact',
    () async {
      final installed = await installer.install(
        actual.absolute.path,
        expectedGeneration: 0,
      );
      final reader = await installed.open();
      try {
        expect(reader.itemCount, 908);
        var ordinal = 0;
        var count = 0;
        while (true) {
          final page = reader.page(afterOrdinal: ordinal, limit: 200);
          if (page.isEmpty) break;
          for (final item in page) {
            expect(
              reader.detail(item.entryId, revision: item.revision),
              isNotNull,
            );
            count++;
          }
          ordinal = page.last.ordinal;
        }
        expect(count, 908);
      } finally {
        reader.dispose();
      }
    },
    skip: !actual.existsSync()
        ? 'Local validated Python package unavailable'
        : false,
  );
}

Uint8List _packed(String text, {int? declaredLength}) {
  final bytes = utf8.encode(text);
  final size = ByteData(4)..setUint32(0, declaredLength ?? bytes.length);
  return Uint8List.fromList([
    ...size.buffer.asUint8List(),
    ...zlib.encode(bytes),
  ]);
}

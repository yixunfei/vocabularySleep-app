import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_frozen_media_v2.dart';

void main() {
  late Database db;
  late Directory root;
  setUp(() async {
    db = sqlite3.openInMemory();
    createLexiconFrozenMediaSchemaV2(db);
    root = await Directory.systemTemp.createTemp('frozen-media-');
  });
  tearDown(() async {
    db.dispose();
    await root.delete(recursive: true);
  });
  Future<String> register(
    int id,
    String book,
    List<int> bytes, {
    String type = 'audio',
  }) async {
    final digest = sha256.convert(bytes).toString();
    final file = File(lexiconFrozenMediaPathV2(root.path, digest));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
    db.execute('INSERT INTO v2_frozen_media VALUES(?,?,?,?,?,?)', [
      id,
      book,
      type,
      'same/source',
      digest,
      bytes.length,
    ]);
    return file.path;
  }

  test(
    'resolver isolates source book and media type and uses fallback only for unknown refs',
    () async {
      final a = await register(1, 'book-a', [1]);
      final b = await register(2, 'book-b', [2]);
      final image = await register(3, 'book-a', [3], type: 'image');
      final store = (await LexiconFrozenMediaV2.open(db, root.path))!;
      const reference = {
        'type': 'audio',
        'source': 'same/source',
        'label': 'title',
        'mimeType': 'audio/mpeg',
      };
      expect(store.resolver('book-a', null)(reference)!.source, a);
      expect(store.resolver('book-b', null)(reference)!.source, b);
      expect(
        store.resolver('book-a', null)({...reference, 'type': 'image'})!.source,
        image,
      );
      expect(store.resolver('unknown', null)(reference), isNull);
      expect(
        store.resolver('book-a', null)({'type': 'audio', 'source': []}),
        isNull,
      );
      var calls = 0;
      final resolve = store.resolver('book-a', (_) {
        calls++;
        return const WordFieldMediaItem(
          type: WordFieldMediaType.link,
          source: 'custom',
        );
      });
      expect(resolve(reference)!.source, a);
      expect(calls, 0);
      expect(resolve({...reference, 'source': 'new'})!.source, 'custom');
      expect(calls, 1);
    },
  );
  test('empty files and deduplicated registered objects verify', () async {
    await register(1, 'a', []);
    await register(2, 'b', []);
    expect(lexiconFrozenMediaInventoryV2(db).length, 1);
    expect(await LexiconFrozenMediaV2.open(db, root.path), isNotNull);
  });
  test(
    'aggregate budgets and invalid metadata fail before file reads',
    () async {
      for (var i = 1; i <= 17; i++) {
        db.execute('INSERT INTO v2_frozen_media VALUES(?,?,?,?,?,?)', [
          i,
          'b',
          'audio',
          'source-$i',
          i.toRadixString(16).padLeft(64, '0'),
          lexiconFrozenMediaFileLimitV2,
        ]);
      }
      expect(() => lexiconFrozenMediaInventoryV2(db), throwsStateError);
      db.execute('DELETE FROM v2_frozen_media');
      await register(1, 'a', [1]);
      db.execute("UPDATE v2_frozen_media SET media_type='unknown'");
      expect(() => lexiconFrozenMediaInventoryV2(db), throwsStateError);
      db.execute("UPDATE v2_frozen_media SET media_type='link'");
      expect(() => lexiconFrozenMediaInventoryV2(db), throwsStateError);
      db.execute(
        "UPDATE v2_frozen_media SET media_type='audio',sha256='../escape'",
      );
      expect(() => lexiconFrozenMediaInventoryV2(db), throwsStateError);
      expect(
        () => lexiconFrozenMediaPathV2(root.path, '../escape'),
        throwsArgumentError,
      );
    },
  );
  test(
    'copy checks complete bytes and refuses an existing destination',
    () async {
      final source = await register(1, 'a', [0, 255, 128]);
      final digest = sha256.convert([0, 255, 128]).toString();
      final target = p.join(root.path, 'copy', digest);
      await copyVerifiedLexiconMediaFileV2(source, target, digest, 3);
      expect(await File(target).readAsBytes(), [0, 255, 128]);
      await expectLater(
        copyVerifiedLexiconMediaFileV2(source, target, digest, 3),
        throwsStateError,
      );
      await expectLater(
        copyVerifiedLexiconMediaFileV2(source, '$target-other', digest, 2),
        throwsStateError,
      );
      expect(await File('$target-other').exists(), isFalse);
    },
  );
  test(
    'junction parents cannot be accepted as frozen or claimed files',
    () async {
      final source = await register(1, 'a', [1, 2]);
      final junction = p.join(root.path, 'junction');
      final result = await Process.run('cmd.exe', [
        '/c',
        'mklink',
        '/J',
        junction,
        p.join(root.path, 'media'),
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      try {
        await expectLater(
          verifyLexiconFrozenMediaFileV2(
            p.join(junction, p.basename(source)),
            p.basename(source),
            2,
          ),
          throwsStateError,
        );
        await expectLater(
          copyVerifiedLexiconMediaFileV2(
            source,
            p.join(junction, 'new'),
            p.basename(source),
            2,
          ),
          throwsStateError,
        );
      } finally {
        // Remove only the junction itself; the test media directory is preserved.
        await Link(junction).delete();
      }
      expect(await File(source).exists(), isTrue);
    },
    skip: !Platform.isWindows,
  );
}

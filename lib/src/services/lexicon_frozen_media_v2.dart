import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../models/word_field.dart';
import '../models/lexicon_entry_v2.dart';
import '../models/lexicon_local_media_reference_v2.dart';
import 'lexicon_word_projection_v2.dart';
import 'lexicon_local_media_draft_v2.dart';

part 'lexicon_local_media_storage_v2.dart';

const lexiconFrozenMediaFileLimitV2 = 64 * 1024 * 1024;
const lexiconFrozenMediaTotalLimitV2 = 1024 * 1024 * 1024;
const lexiconFrozenMediaCountLimitV2 = 10000;

void createLexiconFrozenMediaSchemaV2(Database db) => db.execute('''
  CREATE TABLE v2_frozen_media(
    legacy_media_id INTEGER PRIMARY KEY CHECK(legacy_media_id>0),
    book_id TEXT NOT NULL,media_type TEXT NOT NULL,source TEXT NOT NULL,
    sha256 TEXT NOT NULL,bytes INTEGER NOT NULL CHECK(bytes>=0));
  CREATE INDEX v2_frozen_media_reference ON v2_frozen_media(book_id,media_type,source);
''');

bool hasLexiconFrozenMediaV2(Database db) => db
    .select(
      "SELECT 1 FROM sqlite_master WHERE type='table' AND name='v2_frozen_media'",
    )
    .isNotEmpty;

/// Registered immutable bytes are verified at open/copy boundaries. Paths are
/// derived from digests; no legacy URL/path is interpreted as a local filename.
class LexiconFrozenMediaV2 {
  LexiconFrozenMediaV2._(this.db, this.root, this._verified);
  final Database db;
  final String root;
  final Map<String, (int, DateTime)> _verified;

  static Future<LexiconFrozenMediaV2?> open(Database db, String root) async {
    if (!hasLexiconFrozenMediaV2(db) && !_hasLocalMediaTable(db)) return null;
    final files = lexiconFrozenMediaInventoryV2(db);
    final verified = <String, (int, DateTime)>{};
    for (final row in files) {
      final digest = row['sha256'] as String;
      final file = File(lexiconFrozenMediaPathV2(root, digest));
      await verifyLexiconFrozenMediaFileV2(
        file.path,
        digest,
        row['bytes'] as int,
      );
      verified[digest] = (row['bytes'] as int, await file.lastModified());
    }
    return LexiconFrozenMediaV2._(db, root, verified);
  }

  LexiconMediaResolverV2 resolver(
    String bookId,
    LexiconMediaResolverV2? fallback,
  ) => (reference) {
    if (reference['type'] is! String || reference['source'] is! String) {
      return fallback?.call(reference);
    }
    final isLocal = LexiconLocalMediaReferenceV2.matches(reference);
    if (isLocal) return _resolveLocal(reference);
    if (!hasLexiconFrozenMediaV2(db)) return fallback?.call(reference);
    final rows = db.select(
      '''SELECT DISTINCT sha256,bytes FROM v2_frozen_media
      WHERE book_id=? AND media_type=? AND source=?''',
      [bookId, reference['type'], reference['source']],
    );
    if (rows.isEmpty) return fallback?.call(reference);
    if (rows.length != 1) throw StateError('Ambiguous frozen media reference');
    final digest = rows.single['sha256'] as String;
    return _resolvedFile(reference, digest, rows.single['bytes'] as int);
  };

  WordFieldMediaItem _resolvedFile(Map reference, String digest, int bytes) {
    final evidence = _verified[digest];
    final file = File(lexiconFrozenMediaPathV2(root, digest));
    if (evidence == null ||
        bytes != evidence.$1 ||
        FileSystemEntity.typeSync(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        !p.equals(file.path, file.resolveSymbolicLinksSync()) ||
        file.lengthSync() != evidence.$1 ||
        file.lastModifiedSync() != evidence.$2) {
      throw StateError('Frozen media changed after verification');
    }
    return WordFieldMediaItem.fromJsonMap({...reference, 'source': file.path});
  }
}

List<Row> lexiconFrozenMediaInventoryV2(Database db) {
  final legacy = hasLexiconFrozenMediaV2(db);
  final local = _hasLocalMediaTable(db);
  if (!legacy && !local) return const [];
  final legacyCount = !legacy
      ? 0
      : db.select('SELECT count(*) AS n FROM v2_frozen_media').single['n']
            as int;
  final localCount = !local
      ? 0
      : db.select('SELECT count(*) AS n FROM v2_local_media').single['n']
            as int;
  if (legacyCount + localCount > lexiconFrozenMediaCountLimitV2 ||
      (legacy &&
          db.select('''SELECT 1 FROM v2_frozen_media
      WHERE legacy_media_id<=0 OR book_id='' OR length(book_id)>128 OR length(CAST(source AS BLOB))>16384
      OR source='' OR bytes<0 OR bytes>67108864 LIMIT 1''').isNotEmpty)) {
    throw StateError('Frozen media inventory bounds');
  }
  if (legacy &&
      db.select(
        '''SELECT 1 FROM v2_frozen_media GROUP BY book_id,media_type,source
      HAVING count(DISTINCT sha256)>1 OR count(DISTINCT bytes)>1 LIMIT 1''',
      ).isNotEmpty) {
    throw StateError('Conflicting frozen media references');
  }
  final inventory = [
    if (legacy) 'SELECT sha256,bytes,media_type FROM v2_frozen_media',
    if (local) 'SELECT sha256,bytes,media_type FROM v2_local_media',
  ].join(' UNION ');
  final rows = db.select(inventory);
  final sizes = <String, int>{};
  for (final row in rows) {
    final digest = row['sha256'];
    if (row['bytes'] is! int ||
        (row['bytes'] as int) < 0 ||
        (row['bytes'] as int) > lexiconFrozenMediaFileLimitV2 ||
        digest is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) ||
        !{'image', 'audio', 'video', 'file'}.contains(row['media_type'])) {
      throw StateError('Invalid frozen media metadata');
    }
    final size = row['bytes'] as int;
    if (sizes.containsKey(digest) && sizes[digest] != size) {
      throw StateError('Conflicting frozen media sizes');
    }
    sizes[digest] = size;
  }
  if (sizes.values.fold(0, (sum, size) => sum + size) >
      lexiconFrozenMediaTotalLimitV2) {
    throw StateError('Frozen media total byte limit');
  }
  return db.select(
    'SELECT DISTINCT sha256,bytes FROM ($inventory) ORDER BY sha256',
  );
}

String lexiconFrozenMediaPathV2(String root, String digest) {
  if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
    throw ArgumentError('Invalid media digest');
  }
  return p.join(root, 'media', digest);
}

Future<void> verifyLexiconFrozenMediaFileV2(
  String path,
  String digest,
  int bytes,
) async {
  final file = File(path).absolute;
  if (bytes < 0 ||
      bytes > lexiconFrozenMediaFileLimitV2 ||
      await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file ||
      !p.equals(file.path, await file.resolveSymbolicLinks()) ||
      await file.length() != bytes ||
      (await sha256.bind(file.openRead(0, bytes + 1)).first).toString() !=
          digest ||
      await file.length() != bytes) {
    throw StateError('Frozen media file integrity or path boundary');
  }
}

Future<void> copyVerifiedLexiconMediaFileV2(
  String source,
  String target,
  String digest,
  int bytes,
) async {
  await verifyLexiconFrozenMediaFileV2(source, digest, bytes);
  final output = File(target);
  await output.parent.create(recursive: true);
  if (!p.equals(
        output.parent.path,
        await output.parent.resolveSymbolicLinks(),
      ) ||
      await FileSystemEntity.type(target, followLinks: false) !=
          FileSystemEntityType.notFound) {
    throw StateError('Frozen media copy destination boundary');
  }
  final sink = output.openWrite();
  var copied = 0;
  try {
    await for (final chunk in File(source).openRead(0, bytes + 1)) {
      copied += chunk.length;
      if (copied > bytes) throw StateError('Media grew beyond claimed bytes');
      sink.add(chunk);
      await sink.flush();
    }
  } finally {
    await sink.close();
  }
  await verifyLexiconFrozenMediaFileV2(target, digest, bytes);
  await verifyLexiconFrozenMediaFileV2(source, digest, bytes);
}

/// The caller supplies the sealed DB snapshot, so later registrations cannot
/// change the file inventory being copied into a portable backup/restore.
Future<int> copyLexiconFrozenMediaV2(
  String database,
  String sourceRoot,
  String targetRoot,
) async {
  final db = sqlite3.open(database, mode: OpenMode.readOnly);
  try {
    final files = lexiconFrozenMediaInventoryV2(db);
    for (final row in files) {
      final digest = row['sha256'] as String, bytes = row['bytes'] as int;
      final source = lexiconFrozenMediaPathV2(sourceRoot, digest);
      final target = File(lexiconFrozenMediaPathV2(targetRoot, digest));
      await copyVerifiedLexiconMediaFileV2(source, target.path, digest, bytes);
    }
    return files.length;
  } finally {
    db.dispose();
  }
}

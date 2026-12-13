part of 'lexicon_wordbook_export_v2.dart';

Future<LexiconCollectionImportV2> runLexiconCollectionImportV2(
  String databasePath,
  String contentRoot,
  int wordbookId,
  String directory, {
  LexiconCollectionImportV2? confirmedPreview,
}) => Isolate.run(
  () => _importCollection(
    databasePath,
    contentRoot,
    wordbookId,
    directory,
    confirmedPreview,
  ),
);

const _badCollection = LexiconCollectionImportException(
  LexiconCollectionImportProblem.invalid,
);
final _collectionDigest = RegExp(r'^[a-f0-9]{64}$');

Future<LexiconCollectionImportV2> _importCollection(
  String databasePath,
  String contentRoot,
  int wordbookId,
  String directory,
  LexiconCollectionImportV2? confirmedPreview,
) async {
  final root = await Directory(directory).resolveSymbolicLinks();
  final file = File(p.join(root, 'manifest.json'));
  await LexiconPackageManifestV2.requireFile(file.path);
  final stream = await file.open();
  final List<int> bytes;
  try {
    bytes = await stream.read(LexiconPackageManifestV2.rowLimit + 1);
  } finally {
    await stream.close();
  }
  if (bytes.length > LexiconPackageManifestV2.rowLimit) throw _badCollection;
  final digest = sha256.convert(bytes).toString();
  if (confirmedPreview != null && digest != confirmedPreview.manifestSha256) {
    throw _badCollection;
  }
  final manifest = _collectionObject(jsonDecode(utf8.decode(bytes)));
  final book = _collectionObject(manifest['book']);
  LexiconPackageManifestV2.fields(manifest, {
    'format',
    'exported_at',
    'release_allowed',
    'book',
    'source_packages',
    'ordering',
    'items',
    'payload',
    'includes',
  });
  LexiconPackageManifestV2.fields(book, {
    'wordbook_id',
    'name',
    'path',
    'metadata_json',
    'schema_version',
    'created_at',
    'kind',
    'item_count',
  });
  final count = manifest['items'];
  final path = book['path'];
  if (manifest['format'] != 'lexicon.collection-export.v2' ||
      manifest['release_allowed'] != false ||
      manifest['ordering'] != 'source_book_package_word_id' ||
      DateTime.tryParse('${manifest['exported_at']}') == null ||
      book['kind'] != 'reference_collection' ||
      !{'builtin:task', 'builtin:favorites'}.contains(path) ||
      count is! int ||
      count < 0 ||
      book['item_count'] != count ||
      !_sameCollectionJson(manifest['includes'], const {
        'current_content': true,
        'reference_membership': true,
        'overlay': true,
        'learning_history': false,
        'external_media_bytes': false,
      })) {
    throw _badCollection;
  }
  await LexiconPackageManifestV2.requireFile(databasePath);
  final db = sqlite3.open(
    databasePath,
    mode: confirmedPreview == null ? OpenMode.readOnly : OpenMode.readWrite,
  );
  try {
    assertIsolatedApplicationConnection(db);
    db.execute('PRAGMA foreign_keys=ON; PRAGMA temp_store=FILE');
    final catalogRoot = await Directory(contentRoot).resolveSymbolicLinks();
    db.execute('BEGIN');
    _checkCollectionTarget(db, wordbookId, path as String, catalogRoot);
    try {
      await _stageCollectionRecords(db, root, catalogRoot, manifest, count);
    } on LexiconCollectionImportException {
      rethrow;
    } on Exception {
      throw _badCollection;
    } on StateError {
      throw _badCollection;
    }
    if (confirmedPreview != null) {
      db.execute('COMMIT');
      db.execute('BEGIN IMMEDIATE');
      _checkCollectionTarget(db, wordbookId, path, catalogRoot);
    }
    final added = applyLexiconCollectionImportMembersV2(
      db,
      wordbookId,
      maxAdditions: confirmedPreview?.added,
    );
    db.execute('COMMIT');
    return LexiconCollectionImportV2(
      manifestSha256: digest,
      items: count,
      added: added,
    );
  } finally {
    if (!db.autocommit) db.execute('ROLLBACK');
    db.dispose();
  }
}

void _checkCollectionTarget(Database db, int id, String path, String root) {
  if (!usesReferencedWordbookScope(db, id) ||
      db.select('SELECT path FROM wordbooks WHERE id=?', [id]).single['path'] !=
          path) {
    throw const LexiconCollectionImportException(
      LexiconCollectionImportProblem.wrongCollection,
    );
  }
  if (!p.equals(
    root,
    db.select('SELECT root FROM v2_content_meta').single['root'] as String,
  )) {
    throw StateError('Collection import catalog root mismatch');
  }
  _readExportCollection(db, id);
}

Map<String, Object?> _collectionObject(Object? raw) {
  if (raw is! Map<String, Object?>) throw _badCollection;
  return raw;
}

bool _sameCollectionJson(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every(
          (key) => b.containsKey(key) && _sameCollectionJson(a[key], b[key]),
        );
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_sameCollectionJson(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b && (a is! num || a.runtimeType == b.runtimeType);
}

class _CollectionDigestSink implements Sink<Digest> {
  late Digest digest;
  @override
  void add(Digest data) => digest = data;
  @override
  void close() {}
}

Stream<Map<String, Object?>> _collectionRecords(
  String root,
  String filename,
  Map<String, Object?> declaration,
  int count,
) async* {
  final size = declaration['bytes'];
  final digest = declaration['sha256'];
  if (declaration['path'] != filename ||
      size is! int ||
      size < 0 ||
      size > LexiconPackageManifestV2.packageLimit ||
      digest is! String ||
      !_collectionDigest.hasMatch(digest)) {
    throw _badCollection;
  }
  final file = File(p.join(root, filename));
  await LexiconPackageManifestV2.requireFile(file.path);
  final result = _CollectionDigestSink();
  final hash = sha256.startChunkedConversion(result);
  final line = BytesBuilder(copy: false);
  var read = 0;
  var records = 0;
  void append(List<int> value) {
    if (line.length + value.length > 32 * 1024 * 1024) throw _badCollection;
    line.add(value);
  }

  await for (final chunk in file.openRead(0, size + 1)) {
    read += chunk.length;
    if (read > size) throw _badCollection;
    hash.add(chunk);
    var start = 0;
    for (var i = 0; i < chunk.length; i++) {
      if (chunk[i] != 10) continue;
      append(chunk.sublist(start, i));
      if (++records > count) throw _badCollection;
      yield _collectionObject(jsonDecode(utf8.decode(line.takeBytes())));
      start = i + 1;
    }
    append(chunk.sublist(start));
  }
  hash.close();
  if (read != size ||
      records != count ||
      line.isNotEmpty ||
      result.digest.toString() != digest) {
    throw _badCollection;
  }
}

part of 'lexicon_wordbook_export_v2.dart';

Future<void> _stageCollectionRecords(
  Database db,
  String root,
  String contentRoot,
  Map<String, Object?> manifest,
  int count,
) async {
  db.execute('''
    CREATE TEMP TABLE collection_import_packages(
      book_id TEXT NOT NULL,package_id TEXT NOT NULL,manifest TEXT NOT NULL,
      used INTEGER NOT NULL DEFAULT 0,PRIMARY KEY(book_id,package_id)
    ) WITHOUT ROWID;
    CREATE TEMP TABLE collection_import_members(
      book_id TEXT NOT NULL,item_id TEXT NOT NULL,entry_id TEXT NOT NULL,
      package_id TEXT NOT NULL,revision TEXT NOT NULL,
      source_local INTEGER NOT NULL UNIQUE,source_study TEXT NOT NULL UNIQUE,
      PRIMARY KEY(book_id,item_id)
    ) WITHOUT ROWID;
  ''');
  final packages = _collectionObject(manifest['source_packages']);
  LexiconPackageManifestV2.fields(packages, {
    'path',
    'records',
    'bytes',
    'sha256',
  });
  final records = packages['records'];
  if (records is! int || records < 0 || records > 10000 || records > count) {
    throw _badCollection;
  }
  await for (final row in _collectionRecords(
    root,
    'packages.jsonl',
    packages,
    records,
  )) {
    LexiconPackageManifestV2.fields(row, {'book_id', 'package_id', 'manifest'});
    final (book, version) = _collectionPackageIdentity(row);
    db.execute(
      'INSERT INTO collection_import_packages(book_id,package_id,manifest) VALUES (?,?,?)',
      [book, version, jsonEncode(_collectionObject(row['manifest']))],
    );
  }
  final payload = _collectionObject(manifest['payload']);
  LexiconPackageManifestV2.fields(payload, {'path', 'bytes', 'sha256'});
  LexiconContentRepositoryV2? content;
  var ordinal = 0;
  var previousBook = '', previousVersion = '', previousWord = 0;
  try {
    await for (final row in _collectionRecords(
      root,
      'items.jsonl',
      payload,
      count,
    )) {
      final (book, version) = _collectionPackageIdentity(
        _collectionObject(row['source_package']),
      );
      if (previousBook.compareTo(book) > 0 ||
          (previousBook == book && previousVersion.compareTo(version) > 0)) {
        throw _badCollection;
      }
      if (previousBook != book || previousVersion != version) {
        content?.dispose();
        content = null;
        content = await _openCollectionImportPackage(
          db,
          contentRoot,
          book,
          version,
        );
        previousBook = book;
        previousVersion = version;
        previousWord = 0;
      }
      previousWord = _stageCollectionMember(
        db,
        content!,
        row,
        book,
        version,
        ++ordinal,
        previousWord,
      );
    }
  } finally {
    content?.dispose();
  }
  if (db
      .select('SELECT 1 FROM collection_import_packages WHERE used=0 LIMIT 1')
      .isNotEmpty) {
    throw _badCollection;
  }
}

(String, String) _collectionPackageIdentity(Map<String, Object?> row) {
  final book = row['book_id'];
  final version = row['package_id'];
  LexiconPackageManifestV2.identity(book);
  if (version is! String || !_collectionDigest.hasMatch(version)) {
    throw _badCollection;
  }
  return (book as String, version);
}

Future<LexiconContentRepositoryV2> _openCollectionImportPackage(
  Database db,
  String root,
  String book,
  String version,
) async {
  final declared = db.select(
    'SELECT manifest FROM collection_import_packages WHERE book_id=? AND package_id=?',
    [book, version],
  );
  if (declared.isEmpty) throw _badCollection;
  final (content, manifest) = await _openExportPackage(db, root, book, version)
      .onError(
        (error, stack) => throw LexiconCollectionImportException(
          LexiconCollectionImportProblem.package,
          '$book / $version',
        ),
      );
  try {
    if (!_sameCollectionJson(
      jsonDecode(declared.single['manifest'] as String),
      manifest.data,
    )) {
      throw _badCollection;
    }
    db.execute(
      'UPDATE collection_import_packages SET used=1 WHERE book_id=? AND package_id=?',
      [book, version],
    );
    return content;
  } catch (_) {
    content.dispose();
    rethrow;
  }
}

int _stageCollectionMember(
  Database db,
  LexiconContentRepositoryV2 content,
  Map<String, Object?> row,
  String book,
  String version,
  int ordinal,
  int previousWord,
) {
  LexiconPackageManifestV2.fields(row, {
    'ordinal',
    'source_ordinal',
    'study',
    'source_ref',
    'upstream',
    'entry',
    'overlay',
    'source_package',
    'source_wordbook',
    'source_retired',
  });
  final study = LexiconStudyBindingV2.fromJson(_collectionObject(row['study']));
  final source = _collectionObject(row['source_wordbook']);
  final sourceOrdinal = row['source_ordinal'];
  final retired = row['source_retired'];
  final upstream = LexiconEntryV2.fromJson(_collectionObject(row['upstream']));
  LexiconPackageManifestV2.identity(study.studyId);
  LexiconPackageManifestV2.identity(study.bookItemId);
  if (row['ordinal'] != ordinal ||
      sourceOrdinal is! int ||
      sourceOrdinal < 1 ||
      retired is! bool ||
      study.localId <= previousWord ||
      study.bookId != book ||
      study.entryId != upstream.entryId ||
      source['book_id'] != book ||
      source['package_id'] is! String ||
      !_collectionDigest.hasMatch(source['package_id'] as String) ||
      (!retired && source['package_id'] != version)) {
    throw _badCollection;
  }
  final actual = content.detail(study.entryId, revision: upstream.revision);
  final reference = content.sourceReference(
    itemId: study.bookItemId,
    entryId: study.entryId,
    ordinal: study.legacyWordId == null ? sourceOrdinal : null,
  );
  if (!_sameCollectionJson(actual?.data, upstream.data) ||
      !_sameCollectionJson(reference, row['source_ref'])) {
    throw _badCollection;
  }
  _checkCollectionEffective(row, study, upstream);
  db.execute('INSERT INTO collection_import_members VALUES (?,?,?,?,?,?,?)', [
    book,
    study.bookItemId,
    study.entryId,
    version,
    upstream.revision,
    study.localId,
    study.studyId,
  ]);
  return study.localId;
}

void _checkCollectionEffective(
  Map<String, Object?> row,
  LexiconStudyBindingV2 study,
  LexiconEntryV2 upstream,
) {
  var effective = upstream;
  if (row['overlay'] != null) {
    final overlay = _collectionObject(row['overlay']);
    LexiconPackageManifestV2.fields(overlay, {
      'version',
      'overlay_id',
      'revision',
      'base',
      'operations',
    });
    final base = LexiconEntryV2.fromJson(_collectionObject(overlay['base']));
    final version = overlay['version'];
    final rawOps = overlay['operations'];
    if (version is! int ||
        version < 1 ||
        overlay['overlay_id'] != study.studyId ||
        base.entryId != study.entryId ||
        rawOps is! List ||
        rawOps.length > 256) {
      throw _badCollection;
    }
    final ops = [
      for (final op in rawOps) LexiconOverlayOp.fromJson(_collectionObject(op)),
    ];
    if (overlay['revision'] !=
        lexiconOverlayRevisionV2(
          base.revision,
          jsonEncode([for (final op in ops) op.toJson()]),
        )) {
      throw _badCollection;
    }
    effective = LexiconOverlayV2.resolve(
      base: base,
      upstream: upstream,
      operations: ops,
    ).entry;
  }
  if (!_sameCollectionJson(row['entry'], {
    ...effective.data,
    'revision': lexiconContentRevisionV2(effective.data),
  })) {
    throw _badCollection;
  }
}

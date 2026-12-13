part of 'lexicon_wordbook_export_v2.dart';

Map<String, Object?> _readExportCollection(Database db, int wordbookId) {
  final versions = db.select('SELECT version FROM v2_collection_meta');
  if (versions.length != 1 || versions.single['version'] != 1) {
    throw StateError('Unsupported export collection version');
  }
  // Copied legacy rows have no canonical identity. Never quietly omit them.
  if (db.select('SELECT 1 FROM words WHERE wordbook_id=? LIMIT 1', [
    wordbookId,
  ]).isNotEmpty) {
    throw const LexiconCollectionReconciliationRequired();
  }
  final row = db.select(
    'SELECT id AS wordbook_id,name,path,metadata_json,schema_version,created_at '
    'FROM wordbooks WHERE id=?',
    [wordbookId],
  ).single;
  return {
    ...row,
    'kind': 'reference_collection',
    'item_count': db.select(
      'SELECT count(*) AS n FROM v2_collection_members '
      'WHERE collection_wordbook_id=?',
      [wordbookId],
    ).single['n'],
  };
}

Future<Map<String, Object?>> _writeCollectionPackages(
  Database db,
  String root,
  Directory staging,
) async {
  final payload = File(p.join(staging.path, 'packages.jsonl'));
  final output = await payload.open(mode: FileMode.write);
  var lastBook = '', lastPackage = '';
  var count = 0;
  try {
    while (true) {
      final rows = db.select(
        'SELECT DISTINCT book_id,package_id FROM collection_export_members '
        'WHERE book_id>? OR (book_id=? AND package_id>?) '
        'ORDER BY book_id,package_id LIMIT 1',
        [lastBook, lastBook, lastPackage],
      );
      if (rows.isEmpty) break;
      lastBook = rows.single['book_id'] as String;
      lastPackage = rows.single['package_id'] as String;
      final (content, manifest) = await _openExportPackage(
        db,
        root,
        lastBook,
        lastPackage,
      );
      try {
        await _writeCollectionLine(output, {
          'book_id': lastBook,
          'package_id': lastPackage,
          'manifest': manifest.data,
        });
      } finally {
        content.dispose();
      }
      count++;
    }
    await output.flush();
  } finally {
    await output.close();
  }
  return {
    'path': 'packages.jsonl',
    'records': count,
    'bytes': await payload.length(),
    'sha256': (await sha256.bind(payload.openRead()).first).toString(),
  };
}

Future<(int, int, String)> _writeCollectionPayload(
  Database db,
  String root,
  Map<String, Object?> book,
  File payload,
  Future<void> Function(int)? onProgress,
) async {
  final output = await payload.open(mode: FileMode.write);
  LexiconContentRepositoryV2? content;
  (String, String)? currentPackage;
  int? sourceBookId;
  Map<String, Object?>? sourceBook;
  var completed = 0, lastWord = -1;
  var lastBook = '', lastPackage = '';
  try {
    while (true) {
      // The temporary index groups packages without loading all IDs into Dart.
      final members = db.select(
        'SELECT * FROM collection_export_members '
        'WHERE (book_id,package_id,word_id)>(?,?,?) '
        'ORDER BY book_id,package_id,word_id LIMIT 1',
        [lastBook, lastPackage, lastWord],
      );
      if (members.isEmpty) break;
      final row = members.single;
      lastWord = row['word_id'] as int;
      lastBook = row['book_id'] as String;
      lastPackage = row['package_id'] as String;
      if (sourceBookId != row['wordbook_id']) {
        sourceBook = _readExportBook(db, row['wordbook_id'] as int);
        sourceBookId = row['wordbook_id'] as int;
      }
      if (sourceBook!['book_id'] != row['book_id']) {
        throw StateError('Collection source book mismatch');
      }
      final next = (row['book_id'] as String, row['package_id'] as String);
      if (currentPackage != next) {
        content?.dispose();
        content = null;
        content = (await _openExportPackage(db, root, next.$1, next.$2)).$1;
        currentPackage = next;
      }
      final ordinal = row['sort_index'] as int;
      final record = _readExportRecord(
        db,
        content!,
        {...sourceBook, 'package_id': next.$2},
        lastWord,
        ordinal,
      );
      await _writeCollectionLine(output, {
        ...record,
        'ordinal': completed + 1,
        'source_ordinal': ordinal,
        'source_wordbook': sourceBook,
        'source_package': {'book_id': next.$1, 'package_id': next.$2},
        'source_retired': db.select(
          'SELECT 1 FROM v2_app_retired_words WHERE word_id=?',
          [lastWord],
        ).isNotEmpty,
      });
      completed++;
      if (completed % 100 == 0) await onProgress?.call(completed);
    }
    if (completed != book['item_count']) {
      throw StateError('Collection export count mismatch');
    }
    await output.flush();
  } finally {
    content?.dispose();
    await output.close();
  }
  return (
    completed,
    await payload.length(),
    (await sha256.bind(payload.openRead()).first).toString(),
  );
}

Future<void> _writeCollectionLine(
  RandomAccessFile output,
  Map<String, Object?> record,
) async {
  final bytes = utf8.encode('${jsonEncode(record)}\n');
  if (bytes.length > 32 * 1024 * 1024) {
    throw const FormatException('Export record size limit');
  }
  await output.writeFrom(bytes);
}

void _prepareCollectionMembers(Database db, Map<String, Object?> book) {
  db.execute('''CREATE TEMP TABLE collection_export_members(
    book_id TEXT NOT NULL,package_id TEXT NOT NULL,word_id INTEGER NOT NULL,
    study_id TEXT NOT NULL,wordbook_id INTEGER NOT NULL,sort_index INTEGER NOT NULL,
    PRIMARY KEY(book_id,package_id,word_id),UNIQUE(word_id)) WITHOUT ROWID''');
  db.execute(
    'INSERT INTO collection_export_members '
    'SELECT s.book_id,r.package_id,m.word_id,m.study_id,w.wordbook_id,w.sort_index '
    'FROM v2_collection_members m '
    'JOIN v2_app_word_refs r ON r.word_id=m.word_id AND r.study_id=m.study_id '
    'JOIN v2_study_items s ON s.study_id=m.study_id '
    'JOIN words w ON w.id=m.word_id WHERE m.collection_wordbook_id=?',
    [book['wordbook_id']],
  );
  if (db
          .select('SELECT count(*) AS n FROM collection_export_members')
          .single['n'] !=
      book['item_count']) {
    throw StateError('Missing collection export binding');
  }
}

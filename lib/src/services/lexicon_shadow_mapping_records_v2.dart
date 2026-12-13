part of 'lexicon_shadow_preparation_v2.dart';

Future<Map<String, int>> _buildMappingLedger(
  LexiconShadowPreparationV2 prepared,
  String staging,
  List<LexiconShadowBookSelectionV2> books,
  String? claimsPath,
  Future<void> Function(String)? onStage,
) async {
  final owner = PracticeWriterOwnership.acquire(prepared.sourcePath);
  Database? legacy;
  Database? ledger;
  try {
    legacy = sqlite3.open(
      p.join(prepared.directory, 'baseline.sqlite'),
      mode: OpenMode.readOnly,
    );
    legacy.execute('BEGIN');
    ledger = sqlite3.open(p.join(staging, 'mapping.sqlite'));
    _initializeMapping(ledger, prepared.sourceFingerprint);
    ledger.execute('BEGIN IMMEDIATE');
    _archiveMappingInput(legacy, ledger);
    await onStage?.call('archived');
    await _assignMappingBooks(ledger, books);
    if (claimsPath != null) {
      final copied = p.join(staging, 'claims.jsonl');
      await _copyMappingClaims(claimsPath, copied);
      await _applyMappingClaims(ledger, copied);
    }
    await _verifyMappingPackages(ledger);
    ledger.execute('COMMIT');
    _checkMappingLedger(ledger, prepared.sourceFingerprint);
    final counts = _mappingCounts(ledger);
    if (counts['words'] != prepared.wordCount ||
        counts['words'] != counts['bound']! + counts['quarantine']!) {
      throw StateError('Mapping failed legacy identity conservation');
    }
    return counts;
  } finally {
    ledger?.dispose();
    legacy?.dispose();
    owner.close();
  }
}

void _initializeMapping(Database db, String fingerprint) {
  db.execute('PRAGMA foreign_keys=ON');
  db.execute('''
    CREATE TABLE mapping_meta(version INTEGER NOT NULL,rules TEXT NOT NULL,input_sha TEXT NOT NULL);
    CREATE TABLE books(old_book_id INTEGER PRIMARY KEY,special INTEGER NOT NULL,
      raw_sha TEXT NOT NULL,book_id TEXT UNIQUE,package_id TEXT,package_path TEXT);
    CREATE TABLE words(old_word_id INTEGER PRIMARY KEY,
      old_book_id INTEGER NOT NULL REFERENCES books(old_book_id),
      study_id TEXT NOT NULL UNIQUE,raw_sha TEXT NOT NULL,
      disposition TEXT NOT NULL CHECK(disposition IN ('quarantine','identity_bound')),
      reason TEXT NOT NULL,content_status TEXT NOT NULL CHECK(content_status='pending'),
      item_id TEXT,entry_id TEXT,revision TEXT,evidence TEXT,
      UNIQUE(old_book_id,item_id));
    CREATE TABLE raw_records(kind TEXT NOT NULL,owner_id INTEGER NOT NULL,
      ordinal INTEGER NOT NULL,payload TEXT NOT NULL,PRIMARY KEY(kind,owner_id,ordinal));
  ''');
  db.execute('INSERT INTO mapping_meta VALUES(1,?,?)', [
    _mappingRules,
    fingerprint,
  ]);
}

void _archiveMappingInput(Database source, Database target) {
  final insert = target.prepare('INSERT INTO raw_records VALUES(?,?,?,?)');
  final books = source.prepare('SELECT id,path FROM wordbooks ORDER BY id');
  final words = source.prepare('SELECT id,wordbook_id FROM words ORDER BY id');
  try {
    final bookCursor = books.selectCursor();
    while (bookCursor.moveNext()) {
      final row = bookCursor.current;
      final id = row['id'] as int;
      var n = 0;
      final hash = archiveShadowLegacyBookV2(
        source,
        id,
        (raw) => insert.execute(['book', id, n++, raw]),
      );
      final special = {
        'builtin:favorites',
        'builtin:task',
      }.contains(row['path']);
      target.execute(
        'INSERT INTO books(old_book_id,special,raw_sha) VALUES(?,?,?)',
        [id, special ? 1 : 0, hash],
      );
    }
    final wordCursor = words.selectCursor();
    while (wordCursor.moveNext()) {
      final row = wordCursor.current;
      final id = row['id'] as int;
      var n = 0;
      final hash = archiveShadowLegacyWordV2(
        source,
        id,
        (raw) => insert.execute(['word', id, n++, raw]),
      );
      final special =
          target.select('SELECT special FROM books WHERE old_book_id=?', [
            row['wordbook_id'],
          ]).single['special'] ==
          1;
      target.execute(
        '''INSERT INTO words(old_word_id,old_book_id,study_id,raw_sha,
        disposition,reason,content_status) VALUES(?,?,?,?,'quarantine',?,'pending')''',
        [
          id,
          row['wordbook_id'],
          const Uuid().v4(),
          hash,
          special ? 'collection_origin_unproven' : 'no_explicit_identity',
        ],
      );
    }
  } finally {
    words.dispose();
    books.dispose();
    insert.dispose();
  }
}

Map<String, int> _mappingCounts(Database db) => {
  'books': db.select('SELECT count(*) AS n FROM books').single['n'] as int,
  'words': db.select('SELECT count(*) AS n FROM words').single['n'] as int,
  'bound':
      db
              .select(
                "SELECT count(*) AS n FROM words WHERE disposition='identity_bound'",
              )
              .single['n']
          as int,
  'quarantine':
      db
              .select(
                "SELECT count(*) AS n FROM words WHERE disposition='quarantine'",
              )
              .single['n']
          as int,
};

void _checkMappingLedger(Database db, String fingerprint) {
  final meta = db.select('SELECT * FROM mapping_meta');
  if (meta.length != 1 ||
      meta.single['version'] != 1 ||
      meta.single['rules'] != _mappingRules ||
      meta.single['input_sha'] != fingerprint ||
      db.select('PRAGMA integrity_check').single.values.single != 'ok' ||
      db.select('PRAGMA foreign_key_check').isNotEmpty ||
      db
          .select("SELECT 1 FROM words WHERE content_status!='pending' LIMIT 1")
          .isNotEmpty) {
    throw StateError('Invalid mapping ledger');
  }
}

Future<void> _assignMappingBooks(
  Database db,
  List<LexiconShadowBookSelectionV2> books,
) async {
  final seen = <int>{};
  for (final book in books) {
    final old = db.select('SELECT special FROM books WHERE old_book_id=?', [
      book.oldBookId,
    ]);
    if (!seen.add(book.oldBookId) ||
        old.length != 1 ||
        old.single['special'] != 0) {
      throw StateError(
        'Unknown, duplicate or unresolved collection book assignment',
      );
    }
    final root = Directory(book.directory).absolute.path;
    if (!p.equals(root, await Directory(root).resolveSymbolicLinks())) {
      throw StateError('Mapping package directory boundary');
    }
    final manifest = await LexiconPackageVerifierV2.verify(root);
    if (manifest.packageId != book.packageId) {
      throw StateError('Mapping package differs from reviewed identity');
    }
    db.execute(
      'UPDATE books SET book_id=?,package_id=?,package_path=? WHERE old_book_id=?',
      [manifest.bookId, manifest.packageId, root, book.oldBookId],
    );
  }
}

Future<void> _verifyMappingPackages(Database db) async {
  for (final row in db.select(
    'SELECT book_id,package_id,package_path FROM books WHERE book_id IS NOT NULL',
  )) {
    final root = row['package_path'] as String;
    if (!p.equals(root, await Directory(root).resolveSymbolicLinks())) {
      throw StateError('Mapping package directory boundary');
    }
    final manifest = await LexiconPackageVerifierV2.verify(root);
    if (manifest.packageId != row['package_id'] ||
        manifest.bookId != row['book_id']) {
      throw StateError('Mapping dependency changed');
    }
  }
}

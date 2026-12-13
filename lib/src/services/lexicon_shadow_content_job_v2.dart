part of 'lexicon_shadow_preparation_v2.dart';

const _contentRules = 'legacy-content-staging.v1';
const _contentSeed =
    '0000000000000000000000000000000000000000000000000000000000000000';

Future<LexiconShadowContentV2> createLexiconShadowContentV2({
  required String mappingDirectory,
  required String outputRoot,
}) => Isolate.run(
  () => prepareLexiconShadowContentV2(
    mappingDirectory: mappingDirectory,
    outputRoot: outputRoot,
  ),
);

/// The final directory is fixed before the installer records absolute paths.
/// Failed initialization is retained without a valid job manifest.
Future<LexiconShadowContentV2> prepareLexiconShadowContentV2({
  required String mappingDirectory,
  required String outputRoot,
  Future<void> Function(String directory)? beforePublish,
}) async {
  final mapping = await _reopenMapping(mappingDirectory);
  final mappingFile = p.join(mapping.directory, 'mapping.json');
  final mappingEvidence = await _shadowFileEvidence(mappingFile);
  final m = await _contentReadJson(mappingFile);
  final prepared = await _reopenShadowPreparation(
    m['preparation_directory'] as String,
  );
  final preparation = await _contentReadJson(
    p.join(prepared.directory, 'preparation.json'),
  );
  final root = await Directory(outputRoot).resolveSymbolicLinks();
  final directory = (await Directory(
    p.join(root, 'c${const Uuid().v4().replaceAll('-', '')}'),
  ).create()).path;
  final application = p.join(directory, 'application.sqlite');
  await File(p.join(prepared.directory, 'baseline.sqlite')).copy(application);
  await _verifyShadowFileEvidence(
    application,
    preparation['files']['baseline.sqlite'] as Map,
  );
  _requireShadowFingerprint(
    preparation['input'] as Map,
    _auditShadowPath(application),
  );
  await File(mappingFile).copy(p.join(directory, 'identity_manifest.json'));
  await File(
    p.join(mapping.directory, 'mapping.sqlite'),
  ).copy(p.join(directory, 'identity.sqlite'));
  final manifest = <String, dynamic>{
    'format': 'lexicon.shadow-content.v1',
    'rules': _contentRules,
    'directory': directory,
    'preparation_directory': prepared.directory,
    'preparation': m['preparation'],
    'input': preparation['input'],
    'identity': m['ledger'],
    'identity_manifest': mappingEvidence,
    'switch_allowed': false,
    'redistribution_allowed': false,
  };
  final owner = PracticeWriterOwnership.acquire(application);
  Database? db, identity;
  try {
    db = sqlite3.open(application);
    db.execute('PRAGMA foreign_keys=ON');
    db.execute('PRAGMA journal_mode=DELETE');
    identity = sqlite3.open(
      p.join(directory, 'identity.sqlite'),
      mode: OpenMode.readOnly,
    );
    _initializeContent(
      db,
      prepared.sourceFingerprint,
      (m['ledger'] as Map)['sha256'] as String,
    );
    final installer = await LexiconPackageInstallerV2.open(
      db,
      p.join(directory, 'content'),
    );
    manifest['packages'] = await _freezeContentPackages(identity, installer);
    manifest['schema'] = _contentSchema(db);
    await beforePublish?.call(directory);
    await _verifyContentDependencies(directory, manifest, identity);
    db.execute('BEGIN');
    try {
      _validateContentDatabase(db, identity, manifest);
    } finally {
      db.execute('ROLLBACK');
    }
    final bytes = utf8.encode(jsonEncode(manifest));
    if (bytes.length > 8 * 1024 * 1024) {
      throw StateError('Content job manifest size limit');
    }
    await File(p.join(directory, 'job.json')).writeAsBytes(bytes, flush: true);
    return _contentResult(directory, db, identity);
  } finally {
    identity?.dispose();
    db?.dispose();
    owner.close();
  }
}

Future<List<Map<String, Object?>>> _freezeContentPackages(
  Database identity,
  LexiconPackageInstallerV2 installer,
) async {
  final packages = <Map<String, Object?>>[];
  for (final row in identity.select(
    'SELECT * FROM books WHERE book_id IS NOT NULL ORDER BY old_book_id',
  )) {
    final frozen = await installer.prepare(row['package_path'] as String);
    if (frozen.bookId != row['book_id'] ||
        frozen.packageId != row['package_id']) {
      throw StateError('Content package changed during freezing');
    }
    final manifest = await LexiconPackageManifestV2.read(frozen.directory);
    packages.add({
      'old_book_id': row['old_book_id'],
      'book_id': frozen.bookId,
      'package_id': frozen.packageId,
      'gloss_language': manifest.data['book']['gloss_language'],
    });
  }
  return packages;
}

void _initializeContent(Database db, String input, String mapping) {
  // No AUTOINCREMENT: legacy sqlite_sequence is part of the unchanged input.
  db.execute('''
    CREATE TABLE v2_shadow_content_meta(
      id INTEGER PRIMARY KEY CHECK(id=1),version INTEGER NOT NULL,rules TEXT NOT NULL,
      input_sha TEXT NOT NULL,mapping_sha TEXT NOT NULL,
      phase TEXT NOT NULL CHECK(phase IN ('initialized','staging','content_staged')),
      cursor INTEGER NOT NULL,processed INTEGER NOT NULL,converted INTEGER NOT NULL,
      quarantined INTEGER NOT NULL,media_count INTEGER NOT NULL,chain_sha TEXT NOT NULL);
    CREATE TABLE v2_shadow_content_rows(
      old_word_id INTEGER PRIMARY KEY REFERENCES words(id),
      old_book_id INTEGER NOT NULL REFERENCES wordbooks(id),study_id TEXT NOT NULL UNIQUE,
      raw_sha TEXT NOT NULL,package_id TEXT,entry_id TEXT,revision TEXT,
      status TEXT NOT NULL CHECK(status IN ('converted','quarantine')),
      reason TEXT NOT NULL,reason_detail TEXT,base_json TEXT,ops_json TEXT,content_sha TEXT,
      media_count INTEGER NOT NULL,chain_sha TEXT NOT NULL);
  ''');
  db.execute(
    "INSERT INTO v2_shadow_content_meta VALUES(1,1,?,?,?,'initialized',0,0,0,0,0,?)",
    [_contentRules, input, mapping, _contentSeed],
  );
}

Future<Map<String, dynamic>> _contentReadJson(String path) async {
  final checked = await _regularShadowFile(path);
  if (await File(checked).length() > 8 * 1024 * 1024) {
    throw StateError('Content job manifest size limit');
  }
  final bytes = await File(checked).readAsBytes();
  if (bytes.length > 8 * 1024 * 1024) {
    throw StateError('Content job manifest size limit');
  }
  return Map<String, dynamic>.from(jsonDecode(utf8.decode(bytes)) as Map);
}

List<List<Object?>> _contentSchema(Database db) => [
  for (final row in db.select(
    'SELECT type,name,tbl_name,sql FROM sqlite_master ORDER BY type,name',
  ))
    [
      row['type'],
      row['name'],
      row['tbl_name'],
      sha256.convert(utf8.encode(jsonEncode(row['sql']))).toString(),
    ],
];

LexiconShadowContentV2 _contentResult(
  String directory,
  Database db,
  Database identity,
) {
  final row = db.select('SELECT * FROM v2_shadow_content_meta').single;
  return LexiconShadowContentV2(
    directory: directory,
    phase: row['phase'] as String,
    total:
        identity.select('SELECT count(*) AS n FROM words').single['n'] as int,
    processed: row['processed'] as int,
    converted: row['converted'] as int,
    quarantined: row['quarantined'] as int,
    mediaReferences: row['media_count'] as int,
  );
}

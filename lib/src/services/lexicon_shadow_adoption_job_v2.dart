part of 'lexicon_shadow_preparation_v2.dart';

const _adoptionRules = 'legacy-reference-adoption.v3';

Future<LexiconShadowAdoptionV2> createLexiconShadowAdoptionV2({
  required String contentDirectory,
  required String outputRoot,
  String? mediaClaimsPath,
}) => Isolate.run(
  () => _createShadowAdoption(contentDirectory, outputRoot, mediaClaimsPath),
);

Future<LexiconShadowAdoptionV2> _createShadowAdoption(
  String source,
  String outputRoot,
  String? mediaClaimsPath,
) async {
  final stage = await _contentReadJson(p.join(source, 'job.json'));
  final sourcePath = await _regularShadowFile(
    p.join(source, 'application.sqlite'),
  );
  final root = p.dirname(sourcePath);
  final owner = PracticeWriterOwnership.acquire(sourcePath);
  Database? input, identity;
  try {
    identity = sqlite3.open(
      await _regularShadowFile(p.join(root, 'identity.sqlite')),
      mode: OpenMode.readOnly,
    );
    identity.execute('BEGIN');
    await _verifyContentDependencies(root, stage, identity);
    input = sqlite3.open(sourcePath, mode: OpenMode.readOnly);
    input.execute('BEGIN');
    _validateContentDatabase(input, identity, stage);
    if (_contentResult(root, input, identity).phase != 'content_staged') {
      throw StateError('Reference adoption requires completed content staging');
    }
    final practiceSessions = _adoptionPracticeGate(input);
    final destination = p.join(
      await Directory(outputRoot).resolveSymbolicLinks(),
      'a${const Uuid().v4().replaceAll('-', '')}',
    );
    await Directory(destination).create();
    final evidence = await _shadowFileEvidence(sourcePath);
    await _verifyShadowFileEvidence(sourcePath, evidence);
    await File(sourcePath).copy(p.join(destination, 'input.sqlite'));
    await _verifyShadowFileEvidence(
      p.join(destination, 'input.sqlite'),
      evidence,
    );
    await _verifyShadowFileEvidence(sourcePath, evidence);
    await File(
      p.join(root, 'identity.sqlite'),
    ).copy(p.join(destination, 'identity.sqlite'));
    await File(
      p.join(root, 'identity_manifest.json'),
    ).copy(p.join(destination, 'identity_manifest.json'));
    final stageBytes = utf8.encode(jsonEncode(stage));
    await File(
      p.join(destination, 'stage.json'),
    ).writeAsBytes(stageBytes, flush: true);
    final manifest = <String, dynamic>{
      'format': 'lexicon.shadow-adoption.v3',
      'rules': _adoptionRules,
      'directory': destination,
      'input': evidence,
      'stage': await _shadowFileEvidence(p.join(destination, 'stage.json')),
      'switch_allowed': false,
      'redistribution_allowed': false,
    };
    await _initializeAdoptionCopy(
      destination,
      root,
      stage,
      manifest,
      identity,
      mediaClaimsPath,
      input,
      sourcePath,
      practiceSessions,
    );
    final encoded = utf8.encode(jsonEncode(manifest));
    if (encoded.length > 8 * 1024 * 1024) {
      throw StateError('Adoption manifest size limit');
    }
    await File(
      p.join(destination, 'adoption.json'),
    ).writeAsBytes(encoded, flush: true);
    final target = sqlite3.open(
      p.join(destination, 'application.sqlite'),
      mode: OpenMode.readOnly,
    );
    try {
      return _adoptionResult(destination, target);
    } finally {
      target.dispose();
    }
  } finally {
    input?.dispose();
    identity?.dispose();
    owner.close();
  }
}

Future<void> _initializeAdoptionCopy(
  String directory,
  String source,
  Map stage,
  Map<String, dynamic> manifest,
  Database identity,
  String? mediaClaimsPath,
  Database input,
  String sourcePath,
  List<String> practiceSessions,
) async {
  final path = p.join(directory, 'application.sqlite');
  await File(p.join(directory, 'input.sqlite')).copy(path);
  final owner = PracticeWriterOwnership.acquire(path);
  final db = sqlite3.open(path);
  try {
    db.execute('PRAGMA foreign_keys=ON');
    db.execute('UPDATE v2_content_meta SET root=?', [
      p.join(directory, 'content'),
    ]);
    final installer = await LexiconPackageInstallerV2.open(
      db,
      p.join(directory, 'content'),
    );
    for (final package in (stage['packages'] as List).cast<Map>()) {
      final frozen = await installer.prepare(
        _contentPackagePath(source, package),
      );
      if (frozen.packageId != package['package_id']) {
        throw StateError('Adoption package changed');
      }
    }
    prepareLexiconLegacyAdoptionV2(db);
    db.execute(
      '''CREATE TABLE v2_shadow_adoption_meta(
      id INTEGER PRIMARY KEY CHECK(id=1),rules TEXT NOT NULL,
      phase TEXT NOT NULL CHECK(phase IN ('prepared','adopting','references_ready')))''',
    );
    db.execute(_adoptionBookTableSql);
    db.execute("INSERT INTO v2_shadow_adoption_meta VALUES(1,?,'prepared')", [
      _adoptionRules,
    ]);
    await _freezeAdoptionMedia(
      db,
      identity,
      directory,
      mediaClaimsPath,
      manifest,
    );
    for (final book in identity.select(
      'SELECT * FROM books ORDER BY old_book_id',
    )) {
      final count = db.select(
        'SELECT count(*) AS n FROM words WHERE wordbook_id=?',
        [book['old_book_id']],
      ).single['n'];
      final reason = _adoptionBookReason(db, book, count as int, db);
      final package = (stage['packages'] as List)
          .cast<Map>()
          .where((r) => r['old_book_id'] == book['old_book_id'])
          .firstOrNull;
      db.execute(
        'INSERT INTO v2_shadow_adoption_books VALUES(?,?,?,?,?,?,?,?)',
        [
          book['old_book_id'],
          book['book_id'],
          book['package_id'],
          package?['gloss_language'],
          count,
          reason == null ? 'pending' : 'retained',
          reason ?? 'verified_content',
          0,
        ],
      );
    }
    if (practiceSessions.isNotEmpty) {
      manifest['legacy_practice'] = _freezeAdoptionPractice(
        db,
        input,
        sourcePath,
        practiceSessions,
      );
    }
    manifest['schema'] = _contentSchema(db);
    await _verifyContentDependencies(directory, {
      ...stage,
      'directory': directory,
    }, identity);
    await _verifyAdoptionMediaFiles(db, directory, manifest);
    final baseline = sqlite3.open(
      p.join(directory, 'input.sqlite'),
      mode: OpenMode.readOnly,
    );
    try {
      baseline.execute('BEGIN');
      db.execute('BEGIN');
      _validateAdoptionDatabase(db, baseline, identity, manifest, stage);
      _verifyAdoptionPractice(db, manifest, practiceSessions);
    } finally {
      baseline.dispose();
      if (!db.autocommit) db.execute('ROLLBACK');
    }
  } finally {
    db.dispose();
    owner.close();
  }
}

String? _adoptionBookReason(
  Database db,
  Row book,
  int count,
  Database registry,
) {
  if (book['book_id'] == null) return 'no_verified_package';
  if (count == 0) return 'empty_legacy_book';
  final id = book['old_book_id'];
  if (db.select(
    "SELECT 1 FROM v2_shadow_content_rows WHERE old_book_id=? AND status!='converted' LIMIT 1",
    [id],
  ).isNotEmpty) {
    return 'unresolved_content';
  }
  if (db.select(
        'SELECT 1 FROM v2_shadow_content_rows WHERE old_book_id=? AND media_count>0 LIMIT 1',
        [id],
      ).isNotEmpty &&
      !_adoptionMediaComplete(db, registry, id as int)) {
    return 'media_dependency_unresolved';
  }
  final statement = db.prepare(
    'SELECT study_id,base_json,ops_json FROM v2_shadow_content_rows WHERE old_book_id=?',
  );
  try {
    final cursor = statement.selectCursor([id]);
    while (cursor.moveNext()) {
      if (utf8.encode(_adoptionOverlayPayload(cursor.current)).length >
          4 * 1024 * 1024) {
        return 'overlay_event_size_limit';
      }
    }
  } finally {
    statement.dispose();
  }
  return null;
}

List<String> _adoptionPracticeGate(Database db) {
  final names = db
      .select("SELECT name FROM sqlite_master WHERE type='table'")
      .map((r) => r['name'])
      .toSet();
  if (names.any(adoptedLegacyPracticeTables.contains)) {
    throw StateError(
      'Reference adoption input already contains archived practice',
    );
  }
  final hasSessions = names.contains('practice_sessions');
  final hasRecovery = names.contains('practice_session_recovery');
  if ((hasSessions != hasRecovery) ||
      (hasRecovery &&
          db.select(
            '''SELECT 1 FROM practice_session_recovery r
                WHERE status IN ('active','paused') AND (format_version<>2 OR NOT EXISTS(
                  SELECT 1 FROM practice_sessions s WHERE s.session_id=r.session_id AND s.cursor<s.total)) LIMIT 1''',
          ).isNotEmpty) ||
      (names.contains('practice_task_outbox') &&
          db.select('SELECT 1 FROM practice_task_outbox LIMIT 1').isNotEmpty) ||
      (hasSessions &&
          db.select(
            '''SELECT 1 FROM practice_sessions s WHERE cursor<total
        AND NOT EXISTS(SELECT 1 FROM practice_session_recovery r WHERE r.session_id=s.session_id
          AND (r.status IN ('completed','abandoned') OR r.format_version=2 AND r.status IN ('active','paused'))) LIMIT 1''',
          ).isNotEmpty)) {
    throw StateError(
      'Unresolved legacy practice session or outbox blocks reference adoption',
    );
  }
  if (names.any(
    (n) => {'v2_study_items', 'v2_app_books', 'v2_mutations'}.contains(n),
  )) {
    throw StateError('Reference adoption input already contains user bindings');
  }
  return hasRecovery
      ? db
            .select(
              "SELECT session_id FROM practice_session_recovery WHERE status IN ('active','paused') ORDER BY session_id",
            )
            .map((r) => r['session_id'] as String)
            .toList()
      : const [];
}

LexiconShadowAdoptionV2 _adoptionResult(String directory, Database db) {
  final counts = db.select('''SELECT
    sum(CASE WHEN status='adopted' THEN 1 ELSE 0 END) AS books,
    sum(CASE WHEN status='adopted' THEN expected ELSE 0 END) AS words,
    sum(CASE WHEN status='retained' THEN 1 ELSE 0 END) AS retained_books,
    sum(CASE WHEN status='retained' THEN expected ELSE 0 END) AS retained_words
    FROM v2_shadow_adoption_books''').single;
  return LexiconShadowAdoptionV2(
    directory,
    db.select('SELECT phase FROM v2_shadow_adoption_meta').single['phase']
        as String,
    (counts['books'] ?? 0) as int,
    (counts['words'] ?? 0) as int,
    (counts['retained_books'] ?? 0) as int,
    (counts['retained_words'] ?? 0) as int,
  );
}

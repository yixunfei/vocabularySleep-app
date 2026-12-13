part of 'lexicon_shadow_preparation_v2.dart';

Future<void> _freezeAdoptionMedia(
  Database db,
  Database identity,
  String directory,
  String? claimsPath,
  Map manifest,
) async {
  createLexiconFrozenMediaSchemaV2(db);
  if (claimsPath != null) {
    final original = await _regularShadowFile(claimsPath);
    if (await File(original).length() > 8 * 1024 * 1024) {
      throw StateError('Media claims size limit');
    }
    final evidence = await _shadowFileEvidence(original);
    final frozen = p.join(directory, 'media_claims.jsonl');
    await copyVerifiedLexiconMediaFileV2(
      original,
      frozen,
      evidence['sha256'] as String,
      evidence['bytes'] as int,
    );
    await _verifyShadowFileEvidence(frozen, evidence);
    await _verifyShadowFileEvidence(original, evidence);
    manifest['media_claims'] = evidence;
    var count = 0;
    await for (final line in File(
      frozen,
    ).openRead().transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.trim().isEmpty ||
          utf8.encode(line).length > 32768 ||
          ++count > lexiconFrozenMediaCountLimitV2) {
        throw StateError('Invalid media claim record bounds');
      }
      final claim = jsonDecode(line);
      LexiconPackageManifestV2.fields(claim, {
        'media_id',
        'path',
        'bytes',
        'sha256',
      });
      await _freezeAdoptionMediaClaim(db, identity, directory, claim as Map);
    }
    await _verifyShadowFileEvidence(frozen, evidence);
  } else {
    manifest['media_claims'] = null;
  }
  lexiconFrozenMediaInventoryV2(db);
  manifest['media_registry'] = _adoptionMediaFingerprint(db);
}

Future<void> _freezeAdoptionMediaClaim(
  Database db,
  Database identity,
  String directory,
  Map claim,
) async {
  final id = claim['media_id'],
      path = claim['path'],
      bytes = claim['bytes'],
      digest = claim['sha256'];
  if (id is! int ||
      id < 1 ||
      path is! String ||
      !p.isAbsolute(path) ||
      bytes is! int ||
      bytes < 0 ||
      bytes > lexiconFrozenMediaFileLimitV2 ||
      digest is! String ||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
    throw StateError('Invalid explicit media claim');
  }
  final rows = db.select(
    '''SELECT m.*,w.wordbook_id FROM word_field_media m
    JOIN word_fields f ON f.id=m.word_field_id JOIN words w ON w.id=f.word_id
    WHERE m.id=?''',
    [id],
  );
  if (rows.length != 1) {
    throw StateError('Media claim has no verified source book');
  }
  final row = rows.single;
  final book = identity.select(
    'SELECT book_id FROM books WHERE old_book_id=?',
    [row['wordbook_id']],
  );
  if (book.length != 1 || book.single['book_id'] == null) {
    throw StateError('Media claim has no verified source book');
  }
  db.execute('INSERT INTO v2_frozen_media VALUES(?,?,?,?,?,?)', [
    id,
    book.single['book_id'],
    row['media_type'],
    row['media_source'],
    digest,
    bytes,
  ]);
  // Enforce cumulative size and source ambiguity before copying more bytes.
  lexiconFrozenMediaInventoryV2(db);
  await verifyLexiconFrozenMediaFileV2(path, digest, bytes);
  final target = File(
    lexiconFrozenMediaPathV2(p.join(directory, 'content'), digest),
  );
  if (!await target.exists()) {
    await copyVerifiedLexiconMediaFileV2(path, target.path, digest, bytes);
  }
  await verifyLexiconFrozenMediaFileV2(target.path, digest, bytes);
  await verifyLexiconFrozenMediaFileV2(path, digest, bytes);
}

String _adoptionMediaFingerprint(Database db) {
  lexiconFrozenMediaInventoryV2(db);
  var digest = sha256
      .convert(utf8.encode('frozen-media-registry.v1'))
      .toString();
  final statement = db.prepare(
    'SELECT * FROM v2_frozen_media ORDER BY legacy_media_id',
  );
  try {
    final cursor = statement.selectCursor();
    while (cursor.moveNext()) {
      digest = sha256
          .convert(
            utf8.encode('$digest${jsonEncode(cursor.current.values.toList())}'),
          )
          .toString();
    }
    return digest;
  } finally {
    statement.dispose();
  }
}

bool _adoptionMediaComplete(Database input, Database registry, int book) {
  final statement = input.prepare('''
  SELECT m.id FROM word_field_media m JOIN word_fields f ON f.id=m.word_field_id
  JOIN words w ON w.id=f.word_id WHERE w.wordbook_id=?''');
  try {
    final cursor = statement.selectCursor([book]);
    while (cursor.moveNext()) {
      if (registry.select(
        'SELECT 1 FROM v2_frozen_media WHERE legacy_media_id=?',
        [cursor.current['id']],
      ).isEmpty) {
        return false;
      }
    }
    return true;
  } finally {
    statement.dispose();
  }
}

Future<void> _verifyAdoptionMediaFiles(
  Database db,
  String root,
  Map manifest,
) async {
  final claims = manifest['media_claims'];
  if (claims != null) {
    await _verifyShadowFileEvidence(
      await _regularShadowFile(p.join(root, 'media_claims.jsonl')),
      claims as Map,
    );
  }
  if (_adoptionMediaFingerprint(db) != manifest['media_registry']) {
    throw StateError('Adoption frozen media registry changed');
  }
  await LexiconFrozenMediaV2.open(db, p.join(root, 'content'));
}

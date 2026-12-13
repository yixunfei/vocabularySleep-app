part of 'lexicon_legacy_rollback_v2.dart';

const _practiceSnapshotColumns = [
  'snapshot_id',
  'wordbook_id',
  'item_count',
  'created_at',
  'scope_kind',
  'capture_request_id',
];
const _practiceItemColumns = [
  'snapshot_id',
  'question_index',
  'word_id',
  'study_id',
  'package_id',
  'revision',
  'ordinal',
  'gloss_language',
  'overlay_version',
  'overlay_revision',
  'overlay_event_id',
];

void _validateRollbackPracticeSchema(Database db) {
  for (final spec in {
    'v2_practice_content_snapshots': _practiceSnapshotColumns,
    'v2_practice_content_items': _practiceItemColumns,
  }.entries) {
    if (!_rollbackHasTable(db, spec.key)) continue;
    final columns = db
        .select('PRAGMA table_xinfo(${_rq(spec.key)})')
        .map((r) => r['name'])
        .toList();
    if (jsonEncode(columns) != jsonEncode(spec.value)) {
      throw StateError('Unknown pinned content columns');
    }
  }
  if (!_rollbackHasTable(db, 'v2_practice_content_snapshots')) return;
  final meta = db.select('SELECT version FROM v2_practice_content_meta');
  if (meta.length != 1 || meta.single['version'] != 2) {
    throw StateError('Unsupported pinned content version');
  }
  for (final row in db.select(
    'SELECT snapshot_id,wordbook_id,item_count,scope_kind FROM v2_practice_content_snapshots',
  )) {
    LexiconPracticeContentSnapshotV2.fromJson({
      'id': row['snapshot_id'],
      'wordbookId': row['wordbook_id'],
      'length': row['item_count'],
      if (row['scope_kind'] != 'wordbook') 'scope': row['scope_kind'],
    });
    final counts = db.select(
      'SELECT count(*) n,min(question_index) first,max(question_index) last FROM v2_practice_content_items WHERE snapshot_id=?',
      [row['snapshot_id']],
    ).single;
    if (counts['n'] != row['item_count'] ||
        counts['first'] != 0 ||
        counts['last'] != (row['item_count'] as int) - 1) {
      throw StateError('Incomplete pinned content queue');
    }
  }
}

Future<Map<String, Object?>> _freezeRollbackPractice(
  Database source,
  String staging,
  LexiconFrozenMediaV2? media,
) async {
  final file = p.join(staging, 'practice.sqlite');
  await File(file).create(exclusive: true);
  final target = sqlite3.open(file);
  try {
    target.execute('''PRAGMA foreign_keys=ON;
      CREATE TABLE meta(version INTEGER NOT NULL);
      INSERT INTO meta VALUES(1);
      CREATE TABLE snapshots(snapshot_id TEXT PRIMARY KEY,source_json TEXT NOT NULL);
      CREATE TABLE items(snapshot_id TEXT NOT NULL REFERENCES snapshots(snapshot_id),
        question_index INTEGER NOT NULL,source_json TEXT NOT NULL,binding_json TEXT NOT NULL,
        source_wordbook_id INTEGER NOT NULL,content_json TEXT NOT NULL,content_sha256 TEXT NOT NULL,
        media_json TEXT NOT NULL,PRIMARY KEY(snapshot_id,question_index));''');
    if (_rollbackHasTable(source, 'v2_practice_content_snapshots')) {
      final users = LexiconUserStoreV2(source);
      final packages = <String, LexiconPackageMediaV2>{};
      for (final row in source.select(
        'SELECT rowid,* FROM v2_practice_content_snapshots ORDER BY rowid',
      )) {
        target.execute(
          'INSERT INTO snapshots(rowid,snapshot_id,source_json) VALUES(?,?,?)',
          [
            row['rowid'],
            row['snapshot_id'],
            jsonEncode(Map<String, Object?>.from(row)),
          ],
        );
        final count = row['item_count'] as int;
        for (var index = 0; index < count; index++) {
          await _freezeRollbackPracticeItem(
            source,
            target,
            users,
            media,
            packages,
            staging,
            row['snapshot_id'] as String,
            index,
          );
        }
      }
    }
    _verifyRollbackPracticeInventory(source, target);
    if (target.select('PRAGMA integrity_check').single.values.single != 'ok' ||
        target.select('PRAGMA foreign_key_check').isNotEmpty) {
      throw StateError('Invalid frozen practice output');
    }
  } finally {
    target.dispose();
  }
  return {'file': await lexiconCheckpointEvidenceV2(file)};
}

Future<void> _freezeRollbackPracticeItem(
  Database source,
  Database target,
  LexiconUserStoreV2 users,
  LexiconFrozenMediaV2? media,
  Map<String, LexiconPackageMediaV2> packages,
  String staging,
  String snapshot,
  int index, {
  bool verifyOnly = false,
}) async {
  final pin = source.select(
    'SELECT rowid,* FROM v2_practice_content_items WHERE snapshot_id=? AND question_index=?',
    [snapshot, index],
  ).single;
  final identity = source.select(
    'SELECT s.*,w.wordbook_id FROM v2_study_items s JOIN words w ON w.id=s.local_id WHERE s.local_id=? AND s.study_id=?',
    [pin['word_id'], pin['study_id']],
  );
  if (identity.length != 1) throw StateError('Missing pinned study identity');
  final binding = _rollbackBinding(identity.single);
  final directory = _rollbackPackagePath(p.join(staging, 'content'), {
    'book_id': binding.bookId,
    'package_id': pin['package_id'],
  });
  final repo = await LexiconContentRepositoryV2.openPackage(directory);
  try {
    LexiconPackageMediaV2? package;
    if (repo.hasPackageMedia) {
      package = packages.remove(directory);
      if (package == null) {
        package = await LexiconPackageMediaV2.open(
          directory,
          pin['package_id'] as String,
        );
        if (packages.length == 2) packages.remove(packages.keys.first);
      }
      packages[directory] = package;
    }
    final ordinal = pin['ordinal'] as int;
    final legacyId = binding.legacyWordId;
    repo.sourceReference(
      itemId: binding.bookItemId,
      entryId: binding.entryId,
      ordinal:
          legacyId != null &&
              matchesInitialAdoptedOrdinalV2(
                source,
                studyId: binding.studyId,
                legacyWordId: legacyId,
                packageId: pin['package_id'] as String,
                ordinal: ordinal,
              )
          ? null
          : ordinal,
    );
    final upstream = repo.detail(
      binding.entryId,
      revision: pin['revision'] as String,
    );
    if (upstream == null) {
      throw StateError('Missing historical practice content');
    }
    final view = users.resolvePinned(
      binding.studyId,
      upstream,
      LexiconOverlayPinV2(
        version: pin['overlay_version'] as int,
        revision: pin['overlay_revision'] as String?,
        eventId: pin['overlay_event_id'] as String?,
      ),
    );
    if (view.resolution.conflicts.isNotEmpty) {
      throw StateError('Conflicting historical practice content');
    }
    final (projection, mediaJson) = _projectRollbackPractice(
      view,
      binding,
      identity.single['wordbook_id'] as int,
      pin,
      _rollbackMediaResolver(package, media, binding.bookId),
      staging,
    );
    final content = projection.content.toJson();
    if (utf8.encode(content).length > 4 * 1024 * 1024 ||
        utf8.encode(mediaJson).length > 1024 * 1024) {
      throw StateError('Frozen practice item byte limit');
    }
    if (!verifyOnly) {
      target.execute(
        'INSERT INTO items(rowid,snapshot_id,question_index,source_json,binding_json,source_wordbook_id,content_json,content_sha256,media_json) VALUES(?,?,?,?,?,?,?,?,?)',
        [
          pin['rowid'],
          snapshot,
          index,
          jsonEncode(Map<String, Object?>.from(pin)),
          jsonEncode(binding.toJson()),
          identity.single['wordbook_id'],
          content,
          lexiconContentRevisionV2(projection.content.data),
          mediaJson,
        ],
      );
    }
    final saved = target.select(
      'SELECT * FROM items WHERE snapshot_id=? AND question_index=?',
      [snapshot, index],
    ).single;
    if (saved['binding_json'] != jsonEncode(binding.toJson()) ||
        saved['media_json'] != mediaJson) {
      throw StateError('Frozen practice provenance changed');
    }
    final restored = decodeRollbackPracticeItemV2(
      target.select(
        'SELECT * FROM items WHERE snapshot_id=? AND question_index=?',
        [snapshot, index],
      ).single,
      root: staging,
      fieldLabel: (key) => key,
    );
    if (jsonEncode(restored.word.toJsonMap()) !=
            jsonEncode(projection.word.toJsonMap()) ||
        restored.content.toJson() != content) {
      throw StateError('Frozen practice projection changed');
    }
  } finally {
    repo.dispose();
  }
}

void _verifyRollbackPracticeInventory(Database source, Database frozen) {
  for (final pair in [
    ('v2_practice_content_snapshots', 'snapshots'),
    ('v2_practice_content_items', 'items'),
  ]) {
    final exists = _rollbackHasTable(source, pair.$1);
    final count = exists
        ? source.select('SELECT count(*) n FROM ${pair.$1}').single['n'] as int
        : 0;
    if (frozen.select('SELECT count(*) n FROM ${pair.$2}').single['n'] !=
        count) {
      throw StateError('Frozen practice inventory count changed');
    }
    var offset = 0;
    while (offset < count) {
      final rows = source.select(
        'SELECT rowid,* FROM ${pair.$1} ORDER BY rowid LIMIT 60 OFFSET ?',
        [offset],
      );
      for (final row in rows) {
        final saved = frozen.select(
          'SELECT source_json FROM ${pair.$2} WHERE rowid=?',
          [row['rowid']],
        );
        if (saved.length != 1 ||
            saved.single['source_json'] !=
                jsonEncode(Map<String, Object?>.from(row))) {
          throw StateError('Frozen practice inventory identity changed');
        }
      }
      offset += rows.length;
    }
  }
}

Future<void> _verifyFrozenRollbackPractice(
  Database source,
  String root,
  Map inventory,
  LexiconFrozenMediaV2? frozenMedia,
) async {
  final practiceFile = await requireLexiconCheckpointFileV2(
    p.join(root, 'practice.sqlite'),
  );
  await verifyLexiconCheckpointFileV2(
    practiceFile,
    Map<String, Object?>.from(inventory['file'] as Map),
  );
  final practice = sqlite3.open(practiceFile, mode: OpenMode.readOnly);
  try {
    practice.execute('BEGIN');
    final meta = practice.select('SELECT version FROM meta');
    if (meta.length != 1 ||
        meta.single['version'] != 1 ||
        practice.select('PRAGMA integrity_check').single.values.single !=
            'ok' ||
        practice.select('PRAGMA foreign_key_check').isNotEmpty) {
      throw StateError('Invalid frozen practice artifact');
    }
    _verifyRollbackPracticeInventory(source, practice);
    if (_rollbackHasTable(source, 'v2_practice_content_snapshots')) {
      final users = LexiconUserStoreV2(source);
      final packages = <String, LexiconPackageMediaV2>{};
      for (final snapshot in source.select(
        'SELECT snapshot_id,item_count FROM v2_practice_content_snapshots',
      )) {
        for (var i = 0; i < (snapshot['item_count'] as int); i++) {
          await _freezeRollbackPracticeItem(
            source,
            practice,
            users,
            frozenMedia,
            packages,
            root,
            snapshot['snapshot_id'] as String,
            i,
            verifyOnly: true,
          );
        }
      }
    }
  } finally {
    practice.dispose();
  }
}

(LexiconWordProjectionV2, String) _projectRollbackPractice(
  LexiconUserViewV2 view,
  LexiconStudyBindingV2 binding,
  int wordbookId,
  Map pin,
  LexiconMediaResolverV2? media,
  String staging,
) {
  final resolvedMedia = <String, Object?>{};
  final projection = LexiconWordProjectionV2.fromView(
    view: view,
    binding: binding,
    wordbookId: wordbookId,
    ordinal: pin['ordinal'] as int,
    glossLanguage: pin['gloss_language'] as String,
    packageId: pin['package_id'] as String,
    fieldLabel: (key) => key,
    resolveMedia: (reference) {
      final resolved = media?.call(reference);
      if (resolved == null ||
          !p.isWithin(p.join(staging, 'content'), resolved.source)) {
        throw StateError('Pinned practice media requires frozen content');
      }
      resolvedMedia[jsonEncode(reference)] = {
        ...resolved.toJsonMap(),
        'source': p.relative(resolved.source, from: staging),
      };
      return resolved;
    },
  );
  return (projection, jsonEncode(resolvedMedia));
}

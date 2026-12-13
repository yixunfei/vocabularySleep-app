part of 'lexicon_frozen_media_v2.dart';

bool _hasLocalMediaTable(Database db) => db
    .select(
      "SELECT 1 FROM sqlite_master WHERE type='table' AND name='v2_local_media'",
    )
    .isNotEmpty;

bool hasRegisteredLexiconLocalMediaV2(Database db) =>
    _hasLocalMediaTable(db) &&
    db.select('SELECT 1 FROM v2_local_media LIMIT 1').isNotEmpty;

void createLexiconLocalMediaSchemaV2(Database db) => db.execute('''
  CREATE TABLE IF NOT EXISTS v2_local_media(
    sha256 TEXT PRIMARY KEY, bytes INTEGER NOT NULL CHECK(bytes>0 AND bytes<=67108864),
    media_type TEXT NOT NULL CHECK(media_type IN ('image','audio')),
    mime_type TEXT NOT NULL CHECK(mime_type IN ('image/png','image/jpeg','image/webp','audio/wav'))
  ) WITHOUT ROWID;
''');

extension LexiconLocalMediaStorageV2 on LexiconFrozenMediaV2 {
  WordFieldMediaItem _resolveLocal(Map reference) {
    final media = LexiconLocalMediaReferenceV2.parse(reference);
    final bytes = _registeredLocalMedia(media.digest, media.type, media.mime);
    if (bytes == null) throw StateError('Unregistered local media reference');
    return _resolvedFile(reference, media.digest, bytes);
  }

  int? _registeredLocalMedia(String digest, String type, String mime) {
    final rows = db.select('SELECT * FROM v2_local_media WHERE sha256=?', [
      digest,
    ]);
    if (rows.isEmpty) return null;
    final row = rows.single;
    if (row['media_type'] != type || row['mime_type'] != mime) {
      throw StateError('Local media registration type mismatch');
    }
    return row['bytes'] as int;
  }

  Future<LexiconLocalMediaCommitV2> prepareLocalMedia(
    List<LexiconLocalMediaDraftV2> drafts,
  ) async {
    final commit = LexiconLocalMediaCommitV2._(this);
    if (drafts.isEmpty) return commit;
    final mediaDirectory = Directory(p.join(root, 'media'));
    final pending = Directory(p.join(root, '.pending'));
    await mediaDirectory.create();
    if (!p.equals(
          mediaDirectory.path,
          await mediaDirectory.resolveSymbolicLinks(),
        ) ||
        !p.equals(pending.path, await pending.resolveSymbolicLinks())) {
      throw StateError('Local media storage path boundary');
    }
    commit._pending = await pending.createTemp('local-media-');
    try {
      for (final draft in drafts) {
        final digest = draft.media.digest;
        if (commit._prepared.containsKey(digest)) continue;
        final existing = File(lexiconFrozenMediaPathV2(root, digest));
        final staged = File(p.join(commit._pending!.path, digest));
        await copyVerifiedLexiconMediaFileV2(
          draft.path,
          staged.path,
          digest,
          draft.bytes,
        );
        DateTime? verifiedExisting;
        final stat = await existing.stat();
        if (stat.type != FileSystemEntityType.notFound) {
          await verifyLexiconFrozenMediaFileV2(
            existing.path,
            digest,
            draft.bytes,
          );
          verifiedExisting = stat.modified;
          if ((await existing.stat()).modified != verifiedExisting) {
            throw StateError('Local media changed during preparation');
          }
        }
        commit._prepared[digest] = (draft, staged, verifiedExisting);
      }
      return commit;
    } catch (_) {
      await commit.dispose();
      rethrow;
    }
  }
}

final class LexiconLocalMediaCommitV2 {
  LexiconLocalMediaCommitV2._(this._store);
  final LexiconFrozenMediaV2 _store;
  final _prepared = <String, (LexiconLocalMediaDraftV2, File, DateTime?)>{};
  final _published = <File>[];
  final _verified = <String, (int, DateTime)>{};
  Directory? _pending;

  /// Application writer owns BEGIN IMMEDIATE and commits the overlay together
  /// with this registry. Objects are immutable and available before COMMIT.
  void register(LexiconEntryV2 entry) {
    for (final reference in LexiconLocalMediaReferenceV2.references(
      entry.data,
    )) {
      final media = LexiconLocalMediaReferenceV2.parse(reference);
      final digest = media.digest;
      final bytes = _store._registeredLocalMedia(
        digest,
        media.type,
        media.mime,
      );
      if (bytes != null) {
        if (!_verified.containsKey(digest)) {
          _store._resolvedFile(reference, digest, bytes);
        }
        continue;
      }
      final prepared = _prepared[digest];
      if (prepared == null ||
          prepared.$1.media.mime != media.mime ||
          prepared.$1.media.type != media.type) {
        throw StateError('Local media attachment is unavailable');
      }
      _publish(digest, prepared);
    }
    if (_verified.isNotEmpty) lexiconFrozenMediaInventoryV2(_store.db);
  }

  void _publish(
    String digest,
    (LexiconLocalMediaDraftV2, File, DateTime?) prepared,
  ) {
    final (draft, staged, existing) = prepared;
    final bytes = draft.bytes;
    final target = File(lexiconFrozenMediaPathV2(_store.root, digest));
    if (!p.equals(
      target.parent.path,
      target.parent.resolveSymbolicLinksSync(),
    )) {
      throw StateError('Local media object path boundary');
    }
    if (FileSystemEntity.typeSync(target.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      _published.add(staged.renameSync(target.path));
    } else if (existing == null ||
        target.statSync().type != FileSystemEntityType.file ||
        !p.equals(target.path, target.resolveSymbolicLinksSync()) ||
        target.lengthSync() != bytes ||
        target.lastModifiedSync() != existing) {
      throw StateError('Local media object changed during save');
    }
    _store.db.execute('INSERT INTO v2_local_media VALUES (?,?,?,?)', [
      digest,
      bytes,
      draft.media.type,
      draft.media.mime,
    ]);
    _verified[digest] = (bytes, target.lastModifiedSync());
  }

  void committed() => _store._verified.addAll(_verified);

  void discardUncommittedObjects() {
    for (final file in _published) {
      try {
        file.deleteSync();
      } on FileSystemException {
        // An unregistered immutable object cannot be referenced or backed up.
      }
    }
  }

  Future<void> dispose() async {
    try {
      await _pending?.delete(recursive: true);
    } on FileSystemException {
      // Cleanup does not change the save outcome.
    }
  }
}

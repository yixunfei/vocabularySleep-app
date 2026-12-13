part of 'lexicon_application_delta_v2.dart';

/// Replays a net state delta into a new private copy. It never mutates the
/// supplied baseline, relocates content packages, or switches application paths.
Future<String> replayLexiconApplicationDeltaV2({
  required String deltaDirectory,
  required String sourcePath,
  required String outputRoot,
  bool reverse = false,
}) => Isolate.run(
  () => replayLexiconApplicationDeltaInWorkerV2(
    deltaDirectory: deltaDirectory,
    sourcePath: sourcePath,
    outputRoot: outputRoot,
    reverse: reverse,
  ),
);

Future<String> replayLexiconApplicationDeltaInWorkerV2({
  required String deltaDirectory,
  required String sourcePath,
  required String outputRoot,
  bool reverse = false,
  void Function(String)? onTable,
}) async {
  final manifestPath = await requireLexiconCheckpointFileV2(
    p.join(deltaDirectory, 'delta.json'),
  );
  if (await File(manifestPath).length() > 8 * 1024 * 1024) {
    throw StateError('Delta manifest limit');
  }
  final manifest = jsonDecode(await File(manifestPath).readAsString()) as Map;
  if (manifest['format'] != 'lexicon.application-delta.v1' ||
      manifest['switch_allowed'] != false ||
      manifest['redistribution_allowed'] != false) {
    throw StateError('Unsupported delta contract');
  }
  final payload = p.join(p.dirname(manifestPath), 'delta.sqlite');
  await verifyLexiconCheckpointFileV2(payload, manifest['payload'] as Map);
  final source = await LexiconApplicationCheckpointV2.open(sourcePath);
  try {
    final before = manifest[reverse ? 'after' : 'before'] as Map;
    final after = manifest[reverse ? 'before' : 'after'] as Map;
    if (jsonEncode(source.audit) != jsonEncode(before)) {
      throw StateError('Delta starting state conflict');
    }
    if (before['schema_sha256'] != after['schema_sha256'] ||
        before['user_version'] != after['user_version'] ||
        before['application_id'] != after['application_id']) {
      throw StateError('Delta schema mismatch');
    }
    final names = (manifest['changed_tables'] as List).cast<String>();
    final expectedNames = (before['tables'] as Map).keys
        .where(
          (name) =>
              jsonEncode((before['tables'] as Map)[name]) !=
              jsonEncode((after['tables'] as Map)[name]),
        )
        .cast<String>()
        .toList();
    if (jsonEncode(names) != jsonEncode(expectedNames)) {
      throw StateError('Delta changed table inventory mismatch');
    }
    final root = await Directory(outputRoot).resolveSymbolicLinks();
    final token = const Uuid().v4().replaceAll('-', '');
    final staging = await Directory(root).createTemp('.dr-$token-');
    final copied = await File(
      source.path,
    ).copy(p.join(staging.path, 'application.sqlite'));
    await verifyLexiconCheckpointFileV2(copied.path, source.evidence);
    final target = sqlite3.open(copied.path);
    Database? images;
    try {
      images = sqlite3.open(payload, mode: OpenMode.readOnly)..execute('BEGIN');
      _replayDeltaTables(
        target,
        images,
        names,
        after,
        reverse ? 0 : 1,
        onTable,
      );
    } finally {
      images?.dispose();
      target.dispose();
    }
    await source.verify();
    await verifyLexiconCheckpointFileV2(payload, manifest['payload'] as Map);
    await File(p.join(staging.path, 'replay.json')).writeAsString(
      jsonEncode({
        'format': 'lexicon.application-delta-replay.v1',
        'direction': reverse ? 'reverse' : 'forward',
        'before': before['fingerprint'],
        'after': after['fingerprint'],
        'database': await lexiconCheckpointEvidenceV2(copied.path),
        'switch_allowed': false,
      }),
      flush: true,
    );
    final destination = p.join(root, 'dr-$token');
    await staging.rename(destination);
    return destination;
  } finally {
    source.close();
  }
}

void _replayDeltaTables(
  Database target,
  Database images,
  List<String> names,
  Map after,
  int side,
  void Function(String)? onTable,
) {
  if (images.select('PRAGMA integrity_check').single.values.single != 'ok') {
    throw StateError('Delta payload integrity');
  }
  final triggers = target.select(
    "SELECT name,sql FROM sqlite_master WHERE type='trigger' ORDER BY name",
  );
  target.execute('PRAGMA foreign_keys=OFF; BEGIN IMMEDIATE');
  try {
    for (final trigger in triggers) {
      target.execute('DROP TRIGGER ${_deltaQuote(trigger['name'] as String)}');
    }
    // AUTOINCREMENT writes can change sqlite_sequence while loading other
    // tables. Restore the reviewed sequence image last, even if unchanged.
    final hasSequence = (after['tables'] as Map).containsKey('sqlite_sequence');
    final oldSequence = hasSequence
        ? target.select('SELECT rowid,name,seq FROM sqlite_sequence')
        : null;
    for (final name in names.where((n) => n != 'sqlite_sequence')) {
      _restoreDeltaTable(
        target,
        images,
        name,
        (after['tables'] as Map)[name] as Map,
        side,
      );
      onTable?.call(name);
    }
    if (names.contains('sqlite_sequence')) {
      _restoreDeltaTable(
        target,
        images,
        'sqlite_sequence',
        (after['tables'] as Map)['sqlite_sequence'] as Map,
        side,
      );
      onTable?.call('sqlite_sequence');
    } else if (oldSequence != null) {
      target.execute('DELETE FROM sqlite_sequence');
      for (final row in oldSequence) {
        target.execute(
          'INSERT INTO sqlite_sequence(rowid,name,seq) VALUES(?,?,?)',
          row.values.toList(),
        );
      }
    }
    for (final trigger in triggers) {
      target.execute(trigger['sql'] as String);
    }
    if (jsonEncode(auditLexiconApplicationStateV2(target)) !=
        jsonEncode(after)) {
      throw StateError('Delta terminal state mismatch');
    }
    target.execute('COMMIT');
  } catch (_) {
    if (!target.autocommit) target.execute('ROLLBACK');
    rethrow;
  } finally {
    target.execute('PRAGMA foreign_keys=ON');
  }
}

void _restoreDeltaTable(
  Database target,
  Database images,
  String name,
  Map metadata,
  int side,
) {
  final columns = (metadata['columns'] as List).cast<String>();
  final rowid = metadata['rowid'] as String?;
  final all = [?rowid, ...columns];
  final writable = target
      .select('PRAGMA table_xinfo(${_deltaQuote(name)})')
      .where((r) => r['hidden'] == 0)
      .map((r) => r['name'] as String)
      .toSet();
  final indexes = [
    for (var i = 0; i < all.length; i++)
      if (all[i] == rowid || writable.contains(all[i])) i,
  ];
  target.execute('DELETE FROM ${_deltaQuote(name)}');
  final statement = images.prepare(
    'SELECT ordinal,payload FROM images WHERE side=? AND table_name=? ORDER BY ordinal',
  );
  try {
    final cursor = statement.selectCursor([side, name]);
    var count = 0;
    while (cursor.moveNext()) {
      if (cursor.current['ordinal'] != ++count) {
        throw StateError('Delta image ordering mismatch');
      }
      final payload = cursor.current['payload'] as String;
      if (utf8.encode(payload).length > 64 * 1024 * 1024) {
        throw StateError('Delta row limit');
      }
      final cells = (jsonDecode(payload) as List).cast<List>();
      if (cells.length != all.length) {
        throw StateError('Delta image columns mismatch');
      }
      final values = <Object?>[], expressions = <String>[];
      for (final i in indexes) {
        final cell = cells[i];
        values.add(decodeLexiconTypedCellV2(cell));
        expressions.add(cell.first == 'text' ? 'CAST(? AS TEXT)' : '?');
      }
      target.execute(
        'INSERT INTO ${_deltaQuote(name)}(${indexes.map((i) => _deltaQuote(all[i])).join(',')}) VALUES(${expressions.join(',')})',
        values,
      );
    }
    if (count != metadata['rows']) {
      throw StateError('Delta image row count mismatch');
    }
  } finally {
    statement.dispose();
  }
}

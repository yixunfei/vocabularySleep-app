part of 'lexicon_wordbook_export_v2.dart';

Map<String, Object?> _readExportRecord(
  Database db,
  LexiconContentRepositoryV2 content,
  Map<String, Object?> book,
  int wordId,
  int ordinal,
) {
  final rows = db.select(
    'SELECT s.*,r.package_id,r.revision,w.entry_uid '
    'FROM v2_app_word_refs r JOIN v2_study_items s ON s.study_id=r.study_id '
    'JOIN words w ON w.id=r.word_id WHERE r.word_id=?',
    [wordId],
  );
  if (rows.length != 1) throw StateError('Missing export study binding');
  final row = rows.single;
  if (row['local_id'] != wordId ||
      row['study_id'] != row['entry_uid'] ||
      row['book_id'] != book['book_id'] ||
      row['package_id'] != book['package_id']) {
    throw StateError('Export study binding mismatch');
  }
  final upstream = content.detail(
    row['entry_id'] as String,
    revision: row['revision'] as String,
  );
  if (upstream == null) throw StateError('Missing export canonical content');
  final source = content.sourceReference(
    itemId: row['book_item_id'] as String,
    entryId: upstream.entryId,
    ordinal: row['legacy_word_id'] == null ? ordinal : null,
  );
  final sizes = db.select(
    'SELECT length(CAST(base_json AS BLOB)) AS base_bytes,'
    'length(CAST(ops_json AS BLOB)) AS ops_bytes FROM v2_overlays WHERE study_id=?',
    [row['study_id']],
  );
  if (sizes.any(
    (s) =>
        (s['base_bytes'] as int) > 4 * 1024 * 1024 ||
        (s['ops_bytes'] as int) > 4 * 1024 * 1024,
  )) {
    throw const FormatException('Export overlay size limit');
  }
  final overlays = db.select('SELECT * FROM v2_overlays WHERE study_id=?', [
    row['study_id'],
  ]);
  Map<String, Object?>? overlay;
  var effective = upstream;
  if (overlays.isNotEmpty) {
    final o = overlays.single;
    final base = LexiconEntryV2.fromJson(
      Map<String, Object?>.from(jsonDecode(o['base_json'] as String) as Map),
    );
    final ops = [
      for (final op in jsonDecode(o['ops_json'] as String) as List)
        LexiconOverlayOp.fromJson(Map<String, Object?>.from(op as Map)),
    ];
    if (base.revision != o['base_revision']) {
      throw StateError('Export overlay revision mismatch');
    }
    effective = LexiconOverlayV2.resolve(
      base: base,
      upstream: upstream,
      operations: ops,
    ).entry;
    overlay = {
      'version': o['version'],
      'overlay_id': o['overlay_id'],
      'revision': o['revision'],
      'base': base.data,
      'operations': [for (final op in ops) op.toJson()],
    };
  }
  return {
    'ordinal': ordinal,
    'study': {
      for (final key in [
        'local_id',
        'study_id',
        'book_id',
        'book_item_id',
        'entry_id',
        'legacy_word_id',
      ])
        key: row[key],
    },
    'source_ref': source,
    'upstream': upstream.data,
    'entry': {
      ...effective.data,
      'revision': lexiconContentRevisionV2(effective.data),
    },
    'overlay': overlay,
  };
}

Future<(int, int, String)> _writeExportPayload(
  Database db,
  LexiconContentRepositoryV2 content,
  Map<String, Object?> book,
  File payload,
  Future<void> Function(int)? onProgress,
) async {
  final wordbookId = book['wordbook_id'] as int;
  final expected = book['item_count'] as int;
  final activeScope = _exportActiveScope(db, 'w.id');
  var completed = 0;
  final output = await payload.open(mode: FileMode.write);
  try {
    var ordinal = -1;
    while (true) {
      final rows = db.select(
        'SELECT r.word_id,w.sort_index FROM v2_app_word_refs r '
        'JOIN words w ON w.id=r.word_id WHERE w.wordbook_id=? AND w.sort_index>? '
        'AND $activeScope '
        'ORDER BY w.sort_index LIMIT 1',
        [wordbookId, ordinal],
      );
      if (rows.isEmpty) break;
      ordinal = rows.single['sort_index'] as int;
      final record = _readExportRecord(
        db,
        content,
        book,
        rows.single['word_id'] as int,
        ordinal,
      );
      final bytes = utf8.encode('${jsonEncode(record)}\n');
      if (bytes.length > 32 * 1024 * 1024) {
        throw const FormatException('Export record size limit');
      }
      await output.writeFrom(bytes);
      completed++;
      if (completed % 100 == 0) await onProgress?.call(completed);
    }
    if (completed != expected) {
      throw StateError('Export skipped or duplicated items');
    }
    await output.flush();
  } finally {
    await output.close();
  }
  final bytes = await payload.length();
  final digest = (await sha256.bind(payload.openRead()).first).toString();
  return (completed, bytes, digest);
}

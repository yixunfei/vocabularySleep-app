part of 'lexicon_shadow_preparation_v2.dart';

const _claimsFileLimit = 128 * 1024 * 1024;
const _claimsLineLimit = 16 * 1024;

Future<void> _copyMappingClaims(String source, String destination) async {
  final path = await _regularShadowFile(source);
  if (await File(path).length() > _claimsFileLimit) {
    throw StateError('Mapping claims file size limit');
  }
  final sink = File(destination).openWrite();
  var bytes = 0;
  try {
    await sink.addStream(
      File(path).openRead().map((chunk) {
        bytes += chunk.length;
        if (bytes > _claimsFileLimit) {
          throw StateError('Mapping claims file size limit');
        }
        return chunk;
      }),
    );
    await sink.flush();
  } finally {
    await sink.close();
  }
}

Stream<Map> _mappingClaims(String path) async* {
  var line = <int>[];
  await for (final chunk in File(path).openRead()) {
    for (final byte in chunk) {
      if (byte == 10) {
        yield jsonDecode(utf8.decode(line)) as Map;
        line = <int>[];
      } else {
        if (line.length == _claimsLineLimit) {
          throw StateError('Mapping claim line size limit');
        }
        line.add(byte);
      }
    }
  }
  if (line.isNotEmpty) {
    yield jsonDecode(utf8.decode(line)) as Map;
  }
}

Future<void> _applyMappingClaims(Database ledger, String path) async {
  Database? content;
  String? currentPath;
  Database open(String directory) {
    if (currentPath != directory) {
      content?.dispose();
      content = null;
      currentPath = directory;
      content = sqlite3.open(
        p.join(directory, 'content.sqlite'),
        mode: OpenMode.readOnly,
      );
    }
    return content!;
  }

  try {
    await for (final claim in _mappingClaims(path)) {
      _bindMappingClaim(ledger, claim, open);
    }
  } finally {
    content?.dispose();
  }
}

void _bindMappingClaim(Database db, Map claim, Database Function(String) open) {
  const keys = {'old_word_id', 'legacy_sha256', 'item_id', 'evidence'};
  if (claim.length != keys.length ||
      !claim.keys.toSet().containsAll(keys) ||
      claim['old_word_id'] is! int ||
      (claim['old_word_id'] as int) < 1 ||
      claim['legacy_sha256'] is! String ||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(claim['legacy_sha256'] as String) ||
      claim['item_id'] is! String ||
      (claim['item_id'] as String).length > 128 ||
      claim['evidence'] is! String ||
      (claim['evidence'] as String).trim().isEmpty ||
      (claim['evidence'] as String).length > 2048) {
    throw const FormatException('Invalid explicit legacy identity claim');
  }
  final rows = db.select(
    '''SELECT w.*,b.special,b.package_path,b.book_id FROM words w
    JOIN books b ON b.old_book_id=w.old_book_id WHERE w.old_word_id=?''',
    [claim['old_word_id']],
  );
  if (rows.length != 1 ||
      rows.single['raw_sha'] != claim['legacy_sha256'] ||
      rows.single['disposition'] != 'quarantine' ||
      rows.single['special'] != 0 ||
      rows.single['package_path'] == null) {
    throw StateError('Unknown, stale, repeated or unresolved legacy claim');
  }
  final old = rows.single;
  final content = open(old['package_path'] as String);
  final items = content.select(
    '''SELECT i.item_id,e.entry_id,e.revision
    FROM book_items i JOIN entries e ON e.entry_id=i.entry_id
    WHERE i.book_id=? AND i.item_id=?''',
    [old['book_id'], claim['item_id']],
  );
  if (items.length != 1) {
    throw StateError('Missing exact package item for legacy claim');
  }
  final item = items.single;
  db.execute(
    '''UPDATE words SET disposition='identity_bound',reason='explicit_review',
    item_id=?,entry_id=?,revision=?,evidence=? WHERE old_word_id=?''',
    [
      item['item_id'],
      item['entry_id'],
      item['revision'],
      claim['evidence'],
      claim['old_word_id'],
    ],
  );
}

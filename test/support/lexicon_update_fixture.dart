import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';

import 'lexicon_package_fixture.dart';

/// Real verified package with revised content and independently ordered members.
Future<LexiconPackageFixture> createLexiconUpdateFixture(
  String path,
  LexiconPackageFixture original,
  List<int> members, {
  String lemma = 'updated source',
  String gloss = '更新释义',
  bool rebindEntry = false,
}) async {
  final fixture = await LexiconPackageFixture.create(path, lemma: lemma);
  final entry = fixture.entries.single;
  if (rebindEntry) entry['entry_id'] = '77777777-7777-4777-8777-777777777777';
  entry['senses'] = [
    {
      'glosses': [
        {'language': 'zh', 'text': gloss},
      ],
    },
  ];
  entry['revision'] = lexiconContentRevisionV2(entry);
  fixture.items.clear();
  for (var i = 0; i < members.length; i++) {
    final n = members[i];
    fixture.items.add({
      ...original.items.first,
      'item_id': n <= original.items.length
          ? original.items[n - 1]['item_id']
          : '33333333-3333-4333-8333-${n.toString().padLeft(12, '0')}',
      'entry_id': entry['entry_id'],
      'ordinal': i + 1,
    });
  }
  final db = sqlite3.open(p.join(path, 'content.sqlite'));
  try {
    db.execute('DELETE FROM book_items');
    db.execute('DELETE FROM entries');
    db.execute('INSERT INTO entries VALUES (?,?,?,?,?)', [
      entry['entry_id'],
      entry['revision'],
      lemma,
      'en',
      jsonEncode({
        for (final key in ['senses', 'extensions']) key: entry[key],
      }),
    ]);
    for (final item in fixture.items) {
      db.execute('INSERT INTO book_items VALUES (?,?,?,?,?)', [
        item['item_id'],
        item['book_id'],
        item['entry_id'],
        item['ordinal'],
        jsonEncode(item['source_ref']),
      ]);
    }
  } finally {
    db.dispose();
  }
  fixture.manifest['items'] = fixture.items.length;
  await fixture.writeShard('entries', fixture.entries);
  await fixture.writeShard('items', fixture.items);
  await fixture.resignDatabase();
  return fixture;
}

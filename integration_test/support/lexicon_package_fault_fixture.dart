import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_package_manifest_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';

const faultProbeUpdatedGloss = 'n. 假期\nvi. 休假，度假';

Future<String> copyFaultProbePackage(String source, String dest) async {
  final manifest = await LexiconPackageManifestV2.read(source);
  await Directory(dest).create();
  for (final name in [
    'manifest.json',
    for (final file in manifest.files) file['path'] as String,
  ]) {
    await File(p.join(source, name)).copy(p.join(dest, name));
  }
  return dest;
}

Future<List<int>> changeFaultProbeBytes(String filePath) async {
  final file = File(filePath);
  final original = await file.readAsBytes();
  final changed = original.toList();
  changed[changed.length ~/ 2] ^= 1;
  await file.writeAsBytes(changed, flush: true);
  return original;
}

/// Builds an update from the exact seed installed by the two native runners.
/// Only the first lexical entry's gloss and the dependent digests change.
Future<String> buildFaultProbeUpdate(String seed, String dest) async {
  await copyFaultProbePackage(seed, dest);
  final manifest = await LexiconPackageManifestV2.read(dest);
  final data = manifest.data;
  final info = (data['files'] as List).cast<Map<String, dynamic>>();
  final entries = info.singleWhere((file) => file['kind'] == 'entries');
  final chunk = File(p.join(dest, entries['path'] as String));
  final rows = const LineSplitter()
      .convert(utf8.decode(gzip.decode(await chunk.readAsBytes())))
      .map((line) => jsonDecode(line) as Map<String, dynamic>)
      .toList();
  final first = rows.first;
  expect(first['lemma'], 'vacation');
  first['senses'] = [
    {
      'glosses': [
        {'language': 'zh', 'text': faultProbeUpdatedGloss},
      ],
    },
  ];
  first['revision'] = lexiconContentRevisionV2(first);
  final raw = utf8.encode('${rows.map(jsonEncode).join('\n')}\n');
  await chunk.writeAsBytes(gzip.encode(raw), flush: true);
  entries['uncompressed_bytes'] = raw.length;
  await _updateFileDigest(chunk, entries);
  final file = File(p.join(dest, 'content.sqlite'));
  final database = sqlite3.open(file.path);
  try {
    database.execute(
      'UPDATE entries SET revision=?,detail=? WHERE entry_id=?',
      [
        first['revision'],
        jsonEncode({
          for (final key in first.keys)
            if (!{'entry_id', 'revision', 'lemma', 'language'}.contains(key))
              key: first[key],
        }),
        first['entry_id'],
      ],
    );
  } finally {
    database.dispose();
  }
  await _saveDatabaseDigest(dest, data);
  return dest;
}

Future<void> createFaultProbeSqliteDivergence(String directory) async {
  final manifest = await LexiconPackageManifestV2.read(directory);
  final database = sqlite3.open(p.join(directory, 'content.sqlite'));
  try {
    database.execute('UPDATE entries SET lemma=? WHERE lemma=?', [
      'vacation mismatch',
      'vacation',
    ]);
    expect(
      database.select('PRAGMA integrity_check').single.values.single,
      'ok',
    );
  } finally {
    database.dispose();
  }
  await _saveDatabaseDigest(directory, manifest.data);
}

Future<void> _saveDatabaseDigest(
  String directory,
  Map<String, dynamic> manifest,
) async {
  final sqlite = (manifest['files'] as List)
      .cast<Map<String, dynamic>>()
      .singleWhere((file) => file['kind'] == 'sqlite');
  await _updateFileDigest(File(p.join(directory, 'content.sqlite')), sqlite);
  await File(
    p.join(directory, 'manifest.json'),
  ).writeAsString(jsonEncode(manifest), flush: true);
}

Future<void> _updateFileDigest(File file, Map<String, dynamic> info) async {
  info['bytes'] = await file.length();
  info['sha256'] = (await sha256.bind(file.openRead()).first).toString();
}

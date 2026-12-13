import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_package_manifest_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_shadow_mapping_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_audit_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import 'lexicon_package_fixture.dart';
import 'lexicon_historical_fixture.dart';
import 'lexicon_update_fixture.dart';

Future<Map<String, Object?>> createShadowProcessFixture(
  String root, {
  List<WordFieldMediaItem> media = const [],
  Future<String> Function(Database)? mediaClaims,
  void Function(AppDatabaseService)? configureSource,
  int? historicalVersion,
  File? historicalSchema,
  Future<void> Function(String path, int book, List<int> ids)?
  beforePreparation,
}) async {
  final jobs = await Directory(p.join(root, 'jobs')).create();
  final sourcePath = p.join(root, 'source.sqlite');
  final historical = historicalVersion == null
      ? null
      : await upgradeHistoricalFixture(
          root,
          sourcePath,
          historicalVersion,
          schemaFile: historicalSchema,
        );
  final source = historical == null
      ? await AppDatabaseService.createIsolated(sourcePath)
      : await AppDatabaseService.openIsolated(sourcePath);
  final db = source.isolatedConnection;
  final original = await LexiconPackageFixture.create(p.join(root, 'original'));
  final package = await createLexiconUpdateFixture(
    p.join(root, 'package'),
    original,
    [1, 2],
  );
  late int book;
  final ids = <int>[];
  final claims = <Map<String, Object?>>[];
  String? mediaClaimsPath;
  try {
    db.execute('CREATE TABLE process_sentinel(value BLOB, note TEXT)');
    db.execute(
      "INSERT INTO process_sentinel VALUES(x'00ff80','keep untouched')",
    );
    if (historical == null) {
      db.execute(
        "INSERT INTO wordbooks(name,path) VALUES('process','fixture:process')",
      );
      book = db.lastInsertRowId;
      for (var i = 0; i < 2; i++) {
        source.addWord(
          book,
          WordEntryPayload(
            word: 'personal-$i',
            entryUid: 'legacy-$i',
            fields: [
              WordFieldItem(
                key: 'meaning',
                label: 'Meaning',
                value: 'meaning-$i',
                media: media,
              ),
            ],
          ),
        );
        ids.add(db.select('SELECT max(id) AS n FROM words').single['n'] as int);
      }
      db.execute('UPDATE words SET sort_index=id');
    } else {
      book = historicalBookId;
      ids.addAll(historicalWordIds);
    }
    configureSource?.call(source);
    db.execute('BEGIN');
    try {
      for (var i = 0; i < ids.length; i++) {
        claims.add({
          'old_word_id': ids[i],
          'legacy_sha256': archiveShadowLegacyWordV2(db, ids[i], (_) {}),
          'item_id': package.items[i]['item_id'],
          'evidence': 'explicit-process-fixture',
        });
      }
    } finally {
      db.execute('ROLLBACK');
    }
    mediaClaimsPath = await mediaClaims?.call(db);
  } finally {
    source.dispose();
  }
  await beforePreparation?.call(sourcePath, book, ids);
  final claimsFile = File(p.join(root, 'claims.jsonl'));
  await claimsFile.writeAsString(
    claims.map((r) => '${jsonEncode(r)}\n').join(),
  );
  final prepared = await runLexiconShadowPreparationV2(
    sourcePath: sourcePath,
    outputRoot: jobs.path,
  );
  final mapped = await runLexiconShadowMappingV2(
    preparationDirectory: prepared.directory,
    outputRoot: jobs.path,
    claimsPath: claimsFile.path,
    books: [
      LexiconShadowBookSelectionV2(
        oldBookId: book,
        directory: package.root.path,
        packageId: (await LexiconPackageManifestV2.read(
          package.root.path,
        )).packageId,
      ),
    ],
  );
  final stage = await createLexiconShadowContentV2(
    mappingDirectory: mapped.directory,
    outputRoot: jobs.path,
  );
  await resumeLexiconShadowContentV2(stage.directory);
  final adoption = await createLexiconShadowAdoptionV2(
    contentDirectory: stage.directory,
    outputRoot: jobs.path,
    mediaClaimsPath: mediaClaimsPath,
  );
  final identity = sqlite3.open(
    p.join(adoption.directory, 'identity.sqlite'),
    mode: OpenMode.readOnly,
  );
  try {
    return {
      'job': adoption.directory,
      'stage': stage.directory,
      'source': sourcePath,
      'book': book,
      'ids': ids,
      'historical': ?historical,
      'identities': identity
          .select(
            'SELECT old_word_id,study_id FROM words WHERE old_book_id=? ORDER BY old_word_id',
            [book],
          )
          .map((row) => Map<String, Object?>.from(row))
          .toList(),
    };
  } finally {
    identity.dispose();
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_backup_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_frozen_media_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import 'support/lexicon_shadow_process_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late File media, claims;
  late Map fixture;
  late List<int> mediaIds;
  final bytes = <int>[0, 255, 128, 1, 2, 3, 4];
  String digest() => sha256.convert(bytes).toString();
  List<Map<String, Object?>> records() => [
    for (final id in mediaIds)
      {
        'media_id': id,
        'path': media.path,
        'sha256': digest(),
        'bytes': bytes.length,
      },
  ];
  Future<String> create([List<Map<String, Object?>>? rows]) async {
    await claims.writeAsString(
      (rows ?? records()).map((row) => '${jsonEncode(row)}\n').join(),
    );
    return (await createLexiconShadowAdoptionV2(
      contentDirectory: fixture['stage'] as String,
      outputRoot: p.join(root.path, 'jobs'),
      mediaClaimsPath: claims.path,
    )).directory;
  }

  T inspect<T>(String job, T Function(Database) action) {
    final db = sqlite3.open(p.join(job, 'application.sqlite'));
    try {
      return action(db);
    } finally {
      db.dispose();
    }
  }

  Future<AppDatabaseService> open(String job) =>
      AppDatabaseService.openIsolated(p.join(job, 'application.sqlite'));
  setUp(() async {
    root = await Directory.systemTemp.createTemp('media-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => root.path,
        );
    AppLogService.instance.resetForTest();
    media = File(p.join(root.path, 'original.media'));
    await media.writeAsBytes(bytes);
    claims = File(p.join(root.path, 'media.jsonl'));
    fixture = await createShadowProcessFixture(
      root.path,
      media: const [
        WordFieldMediaItem(
          type: WordFieldMediaType.audio,
          source: 'ambiguous/voice.mp3',
          label: 'original label',
          mimeType: 'audio/mpeg',
        ),
      ],
    );
    final source = sqlite3.open(
      fixture['source'] as String,
      mode: OpenMode.readOnly,
    );
    try {
      mediaIds = source
          .select('SELECT id FROM word_field_media ORDER BY id')
          .map((row) => row['id'] as int)
          .toList();
    } finally {
      source.dispose();
    }
  });
  tearDown(() async {
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await root.delete(recursive: true);
  });

  test(
    'explicit frozen bytes survive offline sources, resume, practice and portable restore',
    () async {
      final job = await create();
      await media.rename('${media.path}.offline');
      await claims.delete();
      await expectLater(
        adoptLexiconShadowReferencesV2(
          job,
          batchSize: 1,
          onBatch: (_, n) async {
            if (n == 1) throw StateError('after-first');
          },
        ),
        throwsStateError,
      );
      expect((await resumeLexiconShadowAdoptionV2(job)).adoptedWords, 2);
      final app = await open(job);
      final catalog = await LexiconApplicationCatalogV2.open(
        app,
        p.join(job, 'content'),
      );
      late String backupDirectory;
      try {
        final word = (await catalog.hydrate(
          app.getWordsLite(fixture['book'] as int).first,
          fieldLabel: (k) => k,
          resolveMedia: (_) => throw StateError('must use frozen media'),
        ))!;
        final item = word.fields
            .singleWhere((f) => f.key == 'meaning')
            .media
            .single;
        expect(item.label, 'original label');
        expect(item.mimeType, 'audio/mpeg');
        expect(await File(item.source).readAsBytes(), bytes);
        expect(
          inspect(job, (db) => db.select('SELECT * FROM word_field_media')),
          isEmpty,
        );
        expect(
          await Directory(p.join(job, 'content', 'media')).list().length,
          1,
        );
        final ids = (fixture['ids'] as List).cast<int>();
        final pin = await catalog.capturePracticeContent(
          wordbookId: fixture['book'] as int,
          orderedIds: [ids.last, ids.first, ids.last],
        );
        final practice = await catalog.readPracticeContent(
          pin.id,
          fieldLabel: (k) => k,
        );
        expect(practice.map((r) => r.word.id), [ids.last, ids.first, ids.last]);
        for (final row in practice) {
          expect(
            row.word.fields
                .singleWhere((f) => f.key == 'meaning')
                .media
                .single
                .source,
            item.source,
          );
        }
        final output = await Directory(p.join(root.path, 'backups')).create();
        backupDirectory = (await catalog.backupApplication(
          output.path,
        )).directory;
      } finally {
        await catalog.close();
        app.dispose();
      }
      final manifestFile = File(p.join(backupDirectory, 'manifest.json'));
      final manifest = jsonDecode(await manifestFile.readAsString()) as Map;
      expect(manifest['format'], 'lexicon.application-backup.v2');
      await manifestFile.writeAsString(
        jsonEncode({...manifest, 'format': 'lexicon.application-backup.v1'}),
      );
      await expectLater(
        verifyLexiconApplicationBackupV2(backupDirectory),
        throwsFormatException,
      );
      await manifestFile.writeAsString(jsonEncode(manifest));
      await Directory(
        p.join(job, 'content', 'media'),
      ).rename(p.join(job, 'media-offline'));
      final output = await Directory(p.join(root.path, 'restores')).create();
      final restored = await restoreLexiconApplicationBackupV2(
        backupDirectory: backupDirectory,
        outputRoot: output.path,
      );
      final recovered = await AppDatabaseService.openIsolated(
        restored.databasePath,
      );
      final reopened = await LexiconApplicationCatalogV2.open(
        recovered,
        restored.contentRoot,
      );
      try {
        final word = (await reopened.hydrate(
          recovered.getWordsLite(fixture['book'] as int).first,
          fieldLabel: (k) => k,
        ))!;
        final source = word.fields
            .singleWhere((f) => f.key == 'meaning')
            .media
            .single
            .source;
        expect(p.isWithin(restored.contentRoot, source), isTrue);
        expect(await File(source).readAsBytes(), bytes);
      } finally {
        await reopened.close();
        recovered.dispose();
      }
      await File(
        lexiconFrozenMediaPathV2(p.join(backupDirectory, 'content'), digest()),
      ).delete();
      await expectLater(
        verifyLexiconApplicationBackupV2(backupDirectory),
        throwsStateError,
      );
    },
  );

  test('missing one explicit reference retains the entire book', () async {
    final job = await create(records().take(1).toList());
    final result = await resumeLexiconShadowAdoptionV2(job);
    expect(result.adoptedWords, 0);
    expect(result.retainedWords, 2);
    expect(
      inspect(job, (db) => db.select('SELECT * FROM word_field_media')).length,
      2,
    );
  });

  test(
    'mismatched hash and size, unknown ID and relative claims reject',
    () async {
      for (final change in [
        {'sha256': '0' * 64},
        {'bytes': 99},
        {'media_id': 999999},
        {'path': 'relative/file'},
        {'bytes': lexiconFrozenMediaFileLimitV2 + 1},
      ]) {
        await expectLater(
          create([
            {...records().first, ...change},
          ]),
          throwsStateError,
        );
      }
    },
  );

  test(
    'duplicate IDs and conflicting content for the same source reject',
    () async {
      await expectLater(
        create([records().first, records().first]),
        throwsA(isA<SqliteException>()),
      );
      final other = File(p.join(root.path, 'other'));
      await other.writeAsBytes([9]);
      await expectLater(
        create([
          records().first,
          {
            ...records().last,
            'path': other.path,
            'bytes': 1,
            'sha256': sha256.convert([9]).toString(),
          },
        ]),
        throwsStateError,
      );
    },
  );

  test(
    'missing source and frozen corruption block creation or resume',
    () async {
      await expectLater(
        create([
          {...records().first, 'path': p.join(root.path, 'absent')},
        ]),
        throwsStateError,
      );
      final job = await create();
      final frozen = File(
        lexiconFrozenMediaPathV2(p.join(job, 'content'), digest()),
      );
      await frozen.writeAsBytes(List.filled(bytes.length, 7));
      await expectLater(resumeLexiconShadowAdoptionV2(job), throwsStateError);
      expect(
        inspect(job, (db) => db.select('SELECT * FROM v2_mutations')),
        isEmpty,
      );
      await frozen.writeAsBytes(bytes);
      expect((await resumeLexiconShadowAdoptionV2(job)).adoptedWords, 2);
      await frozen.writeAsBytes(List.filled(bytes.length, 8));
      final app = await open(job);
      try {
        await expectLater(
          LexiconApplicationCatalogV2.open(app, p.join(job, 'content')),
          throwsStateError,
        );
      } finally {
        app.dispose();
      }
    },
  );

  test(
    'registry tampering and modified claims are rejected before writing',
    () async {
      final job = await create();
      inspect(
        job,
        (db) => db.execute("UPDATE v2_frozen_media SET source='changed'"),
      );
      await expectLater(resumeLexiconShadowAdoptionV2(job), throwsStateError);
      final second = await create();
      await File(p.join(second, 'media_claims.jsonl')).writeAsString('{}');
      await expectLater(
        resumeLexiconShadowAdoptionV2(second),
        throwsStateError,
      );
    },
  );

  test(
    'changed registered files cannot silently fall back to an external resolver',
    () async {
      final job = await create();
      await resumeLexiconShadowAdoptionV2(job);
      final app = await open(job);
      final catalog = await LexiconApplicationCatalogV2.open(
        app,
        p.join(job, 'content'),
      );
      try {
        await File(
          lexiconFrozenMediaPathV2(p.join(job, 'content'), digest()),
        ).writeAsBytes([1]);
        await expectLater(
          catalog.hydrate(
            app.getWordsLite(fixture['book'] as int).first,
            fieldLabel: (k) => k,
            resolveMedia: (_) => const WordFieldMediaItem(
              type: WordFieldMediaType.audio,
              source: 'wrong',
            ),
          ),
          throwsStateError,
        );
      } finally {
        await catalog.close();
        app.dispose();
      }
    },
  );
}

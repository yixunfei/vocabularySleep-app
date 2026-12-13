import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_session_ledger_schema.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_writer_ownership.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import 'support/lexicon_shadow_process_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Map<String, Object?> fixture;
  late String job;
  late List<int> copies;
  late int unadopted;

  T read<T>(String path, T Function(Database) action) {
    final db = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      return action(db);
    } finally {
      db.dispose();
    }
  }

  List<Map<String, Object?>> rows(String directory) => read(
    p.join(directory, 'origins.sqlite'),
    (db) => db
        .select('SELECT * FROM origins ORDER BY copy_word_id')
        .map((r) => Map<String, Object?>.from(r))
        .toList(),
  );

  Map<String, Object?> claim(int copy, int source) => read(
    p.join(job, 'identity.sqlite'),
    (db) => {
      'copy_word_id': copy,
      'source_word_id': source,
      'copy_sha256': db.select(
        'SELECT raw_sha FROM words WHERE old_word_id=?',
        [copy],
      ).single['raw_sha'],
      'source_sha256': db.select(
        'SELECT raw_sha FROM words WHERE old_word_id=?',
        [source],
      ).single['raw_sha'],
      'evidence': 'reviewed explicit fixture relationship',
    },
  );

  Future<String> create(List<Map<String, Object?>>? claims) async {
    final file = File(p.join(root.path, 'origins-claims.jsonl'));
    if (claims != null) {
      await file.writeAsString(claims.map((r) => '${jsonEncode(r)}\n').join());
    }
    return (await createLexiconShadowCollectionOriginsV2(
      adoptionDirectory: job,
      outputRoot: p.join(root.path, 'jobs'),
      claimsPath: claims == null ? null : file.path,
    )).directory;
  }

  Future<String> digest(String file) async =>
      sha256.convert(await File(file).readAsBytes()).toString();

  setUp(() async {
    root = await Directory.systemTemp.createTemp('co-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => root.path,
        );
    AppLogService.instance.resetForTest();
    copies = [];
    fixture = await createShadowProcessFixture(
      root.path,
      configureSource: (service) {
        final db = service.isolatedConnection;
        final favorites =
            db
                    .select(
                      "SELECT id FROM wordbooks WHERE path='builtin:favorites'",
                    )
                    .single['id']
                as int;
        final task =
            db
                    .select(
                      "SELECT id FROM wordbooks WHERE path='builtin:task'",
                    )
                    .single['id']
                as int;
        for (var i = 0; i < 4; i++) {
          service.addWord(
            i == 3 ? task : favorites,
            WordEntryPayload(
              word: 'personal-0',
              entryUid: 'copy-$i',
              fields: [
                WordFieldItem(
                  key: 'meaning',
                  label: 'Meaning',
                  value: i == 1 ? 'different meaning' : 'meaning-0',
                ),
              ],
            ),
          );
          copies.add(
            db.select('SELECT max(id) AS n FROM words').single['n'] as int,
          );
        }
        db.execute(
          "INSERT INTO wordbooks(name,path) VALUES('unmapped','fixture:unmapped')",
        );
        service.addWord(
          db.lastInsertRowId,
          const WordEntryPayload(
            word: 'personal-0',
            entryUid: 'unmapped',
            fields: [],
          ),
        );
        unadopted =
            db.select('SELECT max(id) AS n FROM words').single['n'] as int;
        db.execute(
          'CREATE TABLE custom_history(word_id INTEGER REFERENCES words(id), value BLOB)',
        );
        db.execute("INSERT INTO custom_history VALUES(?,x'00ff80')", [
          copies.first,
        ]);
        db.execute('INSERT INTO progress(word_id,times_correct) VALUES(?,3)', [
          copies.first,
        ]);
        db.execute(
          "INSERT INTO user_marks(word_id,type) VALUES(?,'important')",
          [copies.first],
        );
        db.execute(
          "INSERT INTO word_memory_events(word_id,event_kind) VALUES(?,'review')",
          [copies.first],
        );
        preparePracticeSessionLedger(db);
        db.execute(
          "INSERT INTO practice_sessions VALUES('history','old','[]',0,0,0)",
        );
        db.execute(
          "INSERT INTO practice_session_recovery VALUES('history',2,'{}','{}','completed','t','t')",
        );
      },
    );
    job = fixture['job'] as String;
    await resumeLexiconShadowAdoptionV2(job);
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
    'explicit origin retains identities, differences, unknown relations and all input bytes',
    () async {
      final files = [
        fixture['source'] as String,
        for (final name in [
          'application.sqlite',
          'input.sqlite',
          'identity.sqlite',
        ])
          p.join(job, name),
      ];
      final before = await Future.wait(files.map(digest));
      final source = (fixture['ids'] as List<int>).first;
      final directory = await create([
        claim(copies[0], source),
        claim(copies[1], source),
      ]);
      final result = rows(directory);
      expect(result, hasLength(4));
      expect(result[0]['content_equal'], 1);
      expect(
        result[0]['remainder_equal'],
        0,
      ); // Distinct old entry UID remains evidence.
      expect(result[0]['copy_study_id'], isNot(result[0]['source_study_id']));
      expect(result[0]['copy_word_id'], copies[0]);
      expect(result[0]['source_word_id'], source);
      expect(result[0]['source_package_id'], isNotNull);
      expect(
        jsonDecode(result[0]['relations_json'] as String),
        contains(
          equals({
            'table': 'custom_history',
            'column': 'word_id',
            'rows': 1,
            'scope': 'word_id',
          }),
        ),
      );
      final relations =
          (jsonDecode(result[0]['relations_json'] as String) as List)
              .cast<Map>();
      expect(relations.map((r) => r['table']).toSet(), {
        'custom_history',
        'progress',
        'user_marks',
        'word_memory_events',
        'practice_sessions',
        'practice_session_recovery',
      });
      expect(
        relations.where((r) => r['scope'] == 'unresolved_history'),
        hasLength(2),
      );
      expect(result[1]['content_equal'], 0);
      expect(result[1]['reason'], 'origin_proven_content_differs');
      expect(result[2]['disposition'], 'unclaimed');
      expect(result[2]['source_word_id'], isNull);
      await File(p.join(root.path, 'origins-claims.jsonl')).delete();
      final reopened = await reopenLexiconShadowCollectionOriginsV2(directory);
      expect(reopened.claimed, 2);
      expect(reopened.unclaimed, 2);
      expect(await Future.wait(files.map(digest)), before);
    },
  );

  test(
    'same source duplicates are flagged per collection without folding rows',
    () async {
      final source = (fixture['ids'] as List<int>).first;
      final result = rows(
        await create([for (final copy in copies) claim(copy, source)]),
      );
      expect(result.map((r) => r['duplicate_source']), [1, 1, 1, 0]);
      expect(result.map((r) => r['copy_study_id']).toSet(), hasLength(4));
    },
  );

  test(
    'no claims never guesses origins from equal lemma or contents',
    () async {
      final directory = await create(null);
      final result = await reopenLexiconShadowCollectionOriginsV2(directory);
      expect(result.copies, 4);
      expect(result.claimed, 0);
      expect(result.unclaimed, 4);
      expect(
        rows(directory).every((r) => r['reason'] == 'no_explicit_origin'),
        isTrue,
      );
    },
  );

  test(
    'unadopted ordinary source is explicit but cannot claim content equivalence',
    () async {
      final result = rows(await create([claim(copies.first, unadopted)])).first;
      expect(result['reason'], 'source_not_adopted');
      expect(result['source_word_id'], unadopted);
      expect(result['source_package_id'], isNull);
      expect(result['content_equal'], isNull);
    },
  );

  test(
    'wrong reviewed digest and repeated claim reject the whole publication',
    () async {
      final source = (fixture['ids'] as List<int>).first;
      await expectLater(
        create([
          {...claim(copies.first, source), 'copy_sha256': 'wrong'},
        ]),
        throwsStateError,
      );
      final correct = claim(copies.first, source);
      await expectLater(create([correct, correct]), throwsStateError);
      expect(
        Directory(
          p.join(root.path, 'jobs'),
        ).listSync().where((f) => p.basename(f.path).startsWith('co-')),
        isEmpty,
      );
      expect(rows(await create([correct])).first['source_word_id'], source);
    },
  );

  test(
    'special collection copy cannot masquerade as ordinary source',
    () async {
      await expectLater(
        create([claim(copies.first, copies.last)]),
        throwsStateError,
      );
    },
  );

  test('ledger or frozen claims tampering rejects reopen', () async {
    final source = (fixture['ids'] as List<int>).first;
    final directory = await create([claim(copies.first, source)]);
    final ledger = sqlite3.open(p.join(directory, 'origins.sqlite'));
    ledger.execute('UPDATE origins SET content_equal=1');
    ledger.dispose();
    await expectLater(
      reopenLexiconShadowCollectionOriginsV2(directory),
      throwsStateError,
    );
    final other = await create([claim(copies.first, source)]);
    await File(p.join(other, 'claims.jsonl')).writeAsString('{}\n');
    await expectLater(
      reopenLexiconShadowCollectionOriginsV2(other),
      throwsStateError,
    );
  });

  test('source drift refuses a previously valid ledger', () async {
    final directory = await create(null);
    final db = sqlite3.open(fixture['source'] as String);
    db.execute("UPDATE process_sentinel SET note='changed'");
    db.dispose();
    await expectLater(
      reopenLexiconShadowCollectionOriginsV2(directory),
      throwsStateError,
    );
  });

  test('incomplete adoption refuses collection analysis', () async {
    final next = await createLexiconShadowAdoptionV2(
      contentDirectory: fixture['stage'] as String,
      outputRoot: p.join(root.path, 'jobs'),
    );
    await expectLater(
      createLexiconShadowCollectionOriginsV2(
        adoptionDirectory: next.directory,
        outputRoot: p.join(root.path, 'jobs'),
      ),
      throwsStateError,
    );
  });

  test(
    'ownership contention rejects and then permits retry after release',
    () async {
      final owner = PracticeWriterOwnership.acquire(
        p.join(job, 'application.sqlite'),
      );
      try {
        await expectLater(create(null), throwsA(isA<SqliteException>()));
      } finally {
        owner.close();
      }
      expect(rows(await create(null)), hasLength(4));
    },
  );

  test(
    'changed adoption schema cannot reuse previously reviewed evidence',
    () async {
      final directory = await create(null);
      final db = sqlite3.open(p.join(job, 'application.sqlite'));
      db.execute('CREATE TABLE subsequent_runtime_state(value TEXT)');
      db.dispose();
      await expectLater(
        reopenLexiconShadowCollectionOriginsV2(directory),
        throwsStateError,
      );
      await expectLater(create(null), throwsStateError);
    },
  );

  test('manifest cannot claim merge or switch authorization', () async {
    final directory = await create(null);
    final file = File(p.join(directory, 'origins.json'));
    final manifest = jsonDecode(await file.readAsString()) as Map;
    manifest['merge_allowed'] = true;
    await file.writeAsString(jsonEncode(manifest));
    await expectLater(
      reopenLexiconShadowCollectionOriginsV2(directory),
      throwsStateError,
    );
  });
}

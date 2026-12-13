import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_package_manifest_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_shadow_mapping_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_shadow_preparation_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_audit_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import 'support/lexicon_package_fixture.dart';
import 'support/lexicon_update_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, output;
  late AppDatabaseService app;
  late Database db;
  late LexiconShadowPreparationV2 prepared;
  late LexiconPackageFixture fixture;
  late LexiconShadowBookSelectionV2 selection;
  late int book, secondBook, specialBook;
  late List<int> ids;
  var defaultRequests = 0;
  var sequence = 0;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  int add(int bookId) {
    app.addWord(
      bookId,
      WordEntryPayload(
        word: 'same-${++sequence}',
        entryUid: 'uid-$sequence',
        rawContent: '  raw  ',
        fields: const [
          WordFieldItem(
            key: 'meaning',
            label: 'Meaning',
            value: 'personal',
            style: WordFieldStyle(accentHex: '#112233'),
            tags: ['tag'],
            media: [
              WordFieldMediaItem(
                type: WordFieldMediaType.audio,
                source: 'file:missing.mp3',
              ),
            ],
          ),
        ],
      ),
    );
    return db.select('SELECT max(id) AS n FROM words').single['n'] as int;
  }

  String rawHash(int id) {
    db.execute('BEGIN');
    try {
      return archiveShadowLegacyWordV2(db, id, (_) {});
    } finally {
      db.execute('ROLLBACK');
    }
  }

  Map<String, Object?> claim(int id, int item) => {
    'old_word_id': id,
    'legacy_sha256': rawHash(id),
    'item_id': fixture.items[item]['item_id'],
    'evidence': 'fixture-reviewed-explicit-correspondence',
  };

  Future<String> claimsFile(List<Map<String, Object?>> claims) async {
    final file = File(p.join(root.path, 'claims.jsonl'));
    await file.writeAsString(claims.map((r) => '${jsonEncode(r)}\n').join());
    return file.path;
  }

  Future<LexiconShadowMappingV2> map({
    List<Map<String, Object?>> claims = const [],
    List<LexiconShadowBookSelectionV2>? books,
  }) async => runLexiconShadowMappingV2(
    preparationDirectory: prepared.directory,
    outputRoot: output.path,
    books: books ?? [selection],
    claimsPath: await claimsFile(claims),
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('shadow-map-');
    output = await Directory(p.join(root.path, 'maps')).create();
    defaultRequests = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          defaultRequests++;
          return root.path;
        });
    AppLogService.instance.resetForTest();
    app = await AppDatabaseService.createIsolated(
      p.join(root.path, 'app.sqlite'),
    );
    db = app.isolatedConnection;
    db.execute("INSERT INTO wordbooks(name,path) VALUES('one','fixture:one')");
    book = db.lastInsertRowId;
    db.execute("INSERT INTO wordbooks(name,path) VALUES('two','fixture:two')");
    secondBook = db.lastInsertRowId;
    specialBook = app
        .getWordbooks()
        .singleWhere((b) => b.path == 'builtin:favorites')
        .id;
    ids = [add(book), add(book), add(secondBook), add(specialBook)];
    // Historic copies can share headwords and UIDs even though addWord rejects them.
    db.execute("UPDATE words SET word='same',entry_uid='duplicate-legacy-uid'");
    db.execute(
      "UPDATE wordbooks SET metadata_json='{\"unknown\":[null,false,0]}' WHERE id=?",
      [book],
    );
    db.execute('ALTER TABLE words ADD COLUMN private_extra');
    db.execute(
      "UPDATE words SET private_extra=x'00ff80',extension_json=CAST(x'80' AS TEXT) WHERE id=?",
      [ids.first],
    );
    db.execute('INSERT INTO progress(word_id,times_correct) VALUES(?,9)', [
      ids.first,
    ]);
    db.execute(
      "INSERT INTO user_marks(word_id,type,note) VALUES(?,'important','keep')",
      [ids.first],
    );
    db.execute("INSERT INTO notes(title,content) VALUES('note','body')");
    prepared = await runLexiconShadowPreparationV2(
      sourcePath: app.dbPath,
      outputRoot: (await Directory(p.join(root.path, 'prep')).create()).path,
    );
    final original = await LexiconPackageFixture.create(
      p.join(root.path, 'original'),
    );
    fixture = await createLexiconUpdateFixture(
      p.join(root.path, 'package'),
      original,
      [1, 2],
    );
    selection = LexiconShadowBookSelectionV2(
      oldBookId: book,
      directory: fixture.root.path,
      packageId: (await LexiconPackageManifestV2.read(
        fixture.root.path,
      )).packageId,
    );
  });

  tearDown(() async {
    app.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  test(
    'explicit identities preserve all old IDs, raw content and distinct duplicate studies',
    () async {
      final source = await File(app.dbPath).readAsBytes();
      final baseline = await File(
        p.join(prepared.directory, 'baseline.sqlite'),
      ).readAsBytes();
      final shadow = await File(
        p.join(prepared.directory, 'shadow.sqlite'),
      ).readAsBytes();
      final result = await map(claims: [claim(ids[1], 1), claim(ids[0], 0)]);
      expect(result.wordCount, 4);
      expect(result.boundCount, 2);
      expect(result.quarantineCount, 2);
      expect(defaultRequests, 0);
      final ledger = sqlite3.open(
        p.join(result.directory, 'mapping.sqlite'),
        mode: OpenMode.readOnly,
      );
      try {
        final rows = ledger.select('SELECT * FROM words ORDER BY old_word_id');
        expect(rows.map((r) => r['old_word_id']), ids);
        expect(rows.map((r) => r['study_id']).toSet(), hasLength(4));
        expect(rows.map((r) => r['content_status']).toSet(), {'pending'});
        expect(rows[0]['entry_id'], rows[1]['entry_id']);
        expect(rows[0]['item_id'], isNot(rows[1]['item_id']));
        expect(rows[2]['reason'], 'no_explicit_identity');
        expect(rows[3]['reason'], 'collection_origin_unproven');
        final raw = ledger
            .select(
              "SELECT payload FROM raw_records WHERE kind='word' AND owner_id=? ORDER BY ordinal",
              [ids[0]],
            )
            .map((r) => r['payload'] as String)
            .toList();
        final columns = (jsonDecode(raw[0]) as Map)['columns'] as List;
        final wordValues = jsonDecode(raw[1]) as List;
        expect(wordValues[columns.indexOf('private_extra')], ['blob', 'AP+A']);
        expect(wordValues[columns.indexOf('extension_json')], ['text', 'gA==']);
        expect(wordValues[columns.indexOf('entry_uid')], [
          'text',
          base64Encode(utf8.encode('duplicate-legacy-uid')),
        ]);
        expect(
          raw.join('\n'),
          contains(base64Encode(utf8.encode('file:missing.mp3'))),
        );
        expect(raw.join('\n'), contains(base64Encode(utf8.encode('personal'))));
        expect(
          sha256.convert(utf8.encode('${raw.join('\n')}\n')).toString(),
          rows[0]['raw_sha'],
        );
      } finally {
        ledger.dispose();
      }
      expect(await File(app.dbPath).readAsBytes(), source);
      expect(
        await File(p.join(prepared.directory, 'baseline.sqlite')).readAsBytes(),
        baseline,
      );
      expect(
        await File(p.join(prepared.directory, 'shadow.sqlite')).readAsBytes(),
        shadow,
      );
      expect(
        db.select('SELECT times_correct FROM progress').single['times_correct'],
        9,
      );
      expect(
        db.select('SELECT word_id FROM user_marks').single['word_id'],
        ids.first,
      );
      final reopened = await reopenLexiconShadowMappingV2(result.directory);
      expect(reopened.boundCount, 2);
      final manifest =
          jsonDecode(
                await File(
                  p.join(result.directory, 'mapping.json'),
                ).readAsString(),
              )
              as Map;
      expect(manifest['switch_allowed'], false);
      expect(manifest['redistribution_allowed'], false);
    },
  );

  test(
    'missing claims retain every word and collection without lemma guessing',
    () async {
      final result = await runLexiconShadowMappingV2(
        preparationDirectory: prepared.directory,
        outputRoot: output.path,
      );
      expect(result.boundCount, 0);
      expect(result.quarantineCount, 4);
      expect(
        (await reopenLexiconShadowMappingV2(result.directory)).wordCount,
        4,
      );
    },
  );

  for (final problem in [
    'stale',
    'unknown',
    'item',
    'duplicate_word',
    'duplicate_item',
    'cross_book',
    'collection',
  ]) {
    test(
      'rejects $problem identity claims without publishing or modifying source',
      () async {
        final input = claim(ids.first, 0);
        final rows = [input];
        switch (problem) {
          case 'stale':
            input['legacy_sha256'] = '0' * 64;
          case 'unknown':
            input['old_word_id'] = 99999;
          case 'item':
            input['item_id'] = '99999999-9999-4999-8999-999999999999';
          case 'duplicate_word':
            rows.add(claim(ids.first, 1));
          case 'duplicate_item':
            rows.add(claim(ids[1], 0));
          case 'cross_book':
            rows[0] = claim(ids[2], 0);
          case 'collection':
            rows[0] = claim(ids[3], 0);
        }
        await expectLater(
          map(claims: rows),
          throwsA(anyOf(isA<StateError>(), isA<SqliteException>())),
        );
        expect(
          output.listSync().whereType<Directory>().every(
            (d) => p.basename(d.path).startsWith('.shadow-map-'),
          ),
          true,
        );
        expect(db.select('SELECT count(*) AS n FROM words').single['n'], 4);
        expect(
          (await reopenLexiconShadowPreparationV2(
            prepared.directory,
          )).wordCount,
          4,
        );
      },
    );
  }

  test(
    'book assignments reject duplicate targets, unknown books and special copies',
    () async {
      for (final id in [99999, specialBook]) {
        await expectLater(
          map(
            books: [
              LexiconShadowBookSelectionV2(
                oldBookId: id,
                directory: selection.directory,
                packageId: selection.packageId,
              ),
            ],
          ),
          throwsStateError,
        );
      }
      await expectLater(map(books: [selection, selection]), throwsStateError);
      await expectLater(
        map(
          books: [
            selection,
            LexiconShadowBookSelectionV2(
              oldBookId: secondBook,
              directory: selection.directory,
              packageId: selection.packageId,
            ),
          ],
        ),
        throwsA(isA<SqliteException>()),
      );
    },
  );

  test('pins package identity and fully checks shard integrity', () async {
    await expectLater(
      map(
        books: [
          LexiconShadowBookSelectionV2(
            oldBookId: book,
            directory: selection.directory,
            packageId: '0' * 64,
          ),
        ],
      ),
      throwsStateError,
    );
    await File(
      p.join(fixture.root.path, 'items-00000.jsonl.gz'),
    ).writeAsBytes([0, 1, 2]);
    await expectLater(map(), throwsFormatException);
  });

  test(
    'source changes during mapping preserve failure evidence and refuse publication',
    () async {
      await expectLater(
        prepareLexiconShadowMappingV2(
          preparationDirectory: prepared.directory,
          outputRoot: output.path,
          onStage: (stage) async {
            if (stage == 'archived') {
              db.execute("UPDATE notes SET content='changed'");
            }
          },
        ),
        throwsStateError,
      );
      expect(output.listSync(), hasLength(1));
      expect(
        File(
          p.join(output.listSync().single.path, 'mapping.json'),
        ).existsSync(),
        false,
      );
      expect(
        File(
          p.join(output.listSync().single.path, 'mapping.sqlite'),
        ).existsSync(),
        true,
      );
    },
  );

  test('late ledger modification is not sealed as a valid mapping', () async {
    await expectLater(
      prepareLexiconShadowMappingV2(
        preparationDirectory: prepared.directory,
        outputRoot: output.path,
        onStage: (stage) async {
          if (stage == 'mapped') {
            final other = sqlite3.open(
              p.join(output.listSync().single.path, 'mapping.sqlite'),
            );
            try {
              other.execute("UPDATE words SET evidence='tampered'");
            } finally {
              other.dispose();
            }
          }
        },
      ),
      throwsStateError,
    );
  });

  test(
    'reopen checks ledger, claims, counts, rules and package changes',
    () async {
      final result = await map(claims: [claim(ids.first, 0)]);
      final manifestFile = File(p.join(result.directory, 'mapping.json'));
      final original = await manifestFile.readAsString();
      final m = jsonDecode(original) as Map;
      m['counts']['words'] = 99;
      await manifestFile.writeAsString(jsonEncode(m));
      await expectLater(
        reopenLexiconShadowMappingV2(result.directory),
        throwsStateError,
      );
      m['rules'] = 'future';
      await manifestFile.writeAsString(jsonEncode(m));
      await expectLater(
        reopenLexiconShadowMappingV2(result.directory),
        throwsStateError,
      );
      await manifestFile.writeAsString(original);
      final claims = File(p.join(result.directory, 'claims.jsonl'));
      final before = await claims.readAsBytes();
      await claims.writeAsString('changed');
      await expectLater(
        reopenLexiconShadowMappingV2(result.directory),
        throwsStateError,
      );
      await claims.writeAsBytes(before);
      await File(
        p.join(fixture.root.path, 'items-00000.jsonl.gz'),
      ).writeAsBytes([0]);
      await expectLater(
        reopenLexiconShadowMappingV2(result.directory),
        throwsFormatException,
      );
      final ledger = sqlite3.open(p.join(result.directory, 'mapping.sqlite'));
      ledger.execute("UPDATE words SET reason='changed'");
      ledger.dispose();
      await expectLater(
        reopenLexiconShadowMappingV2(result.directory),
        throwsStateError,
      );
    },
  );

  test(
    'claims reject empty evidence, extra fields, malformed UTF8 and oversized lines',
    () async {
      for (final value in [
        {...claim(ids.first, 0), 'evidence': ''},
        {...claim(ids.first, 0), 'guess': true},
      ]) {
        await expectLater(map(claims: [value]), throwsFormatException);
      }
      final file = File(p.join(root.path, 'bad.jsonl'));
      for (final bytes in [
        [0x80, 10],
        List.filled(17000, 32),
      ]) {
        await file.writeAsBytes(bytes);
        await expectLater(
          runLexiconShadowMappingV2(
            preparationDirectory: prepared.directory,
            outputRoot: output.path,
            books: [selection],
            claimsPath: file.path,
          ),
          throwsA(anyOf(isA<FormatException>(), isA<StateError>())),
        );
      }
    },
  );

  test(
    'book request is frozen and abandoned attempts do not lose ownership',
    () async {
      await expectLater(
        prepareLexiconShadowMappingV2(
          preparationDirectory: prepared.directory,
          outputRoot: output.path,
          onStage: (stage) async {
            if (stage == 'archived') throw StateError('injected interruption');
          },
        ),
        throwsStateError,
      );
      final books = [selection];
      final pending = prepareLexiconShadowMappingV2(
        preparationDirectory: prepared.directory,
        outputRoot: output.path,
        books: books,
        claimsPath: await claimsFile([claim(ids.first, 0)]),
      );
      books.clear();
      expect((await pending).boundCount, 1);
      expect(output.listSync(), hasLength(2));
    },
  );

  for (final target in ['claims', 'package']) {
    test('late $target changes reject publication', () async {
      await expectLater(
        prepareLexiconShadowMappingV2(
          preparationDirectory: prepared.directory,
          outputRoot: output.path,
          books: [selection],
          claimsPath: await claimsFile([claim(ids.first, 0)]),
          onStage: (stage) async {
            if (stage == 'mapped') {
              final path = target == 'claims'
                  ? p.join(output.listSync().single.path, 'claims.jsonl')
                  : p.join(fixture.root.path, 'items-00000.jsonl.gz');
              await File(path).writeAsBytes([0]);
            }
          },
        ),
        throwsA(anyOf(isA<StateError>(), isA<FormatException>())),
      );
      expect(
        File(
          p.join(output.listSync().single.path, 'mapping.json'),
        ).existsSync(),
        false,
      );
    });
  }

  test('reopen rejects a now stale prepared source', () async {
    final result = await map(claims: [claim(ids.first, 0)]);
    db.execute("UPDATE notes SET content='new state'");
    await expectLater(
      reopenLexiconShadowMappingV2(result.directory),
      throwsStateError,
    );
    expect(File(p.join(result.directory, 'mapping.sqlite')).existsSync(), true);
  });
}

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_rollback_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_runtime_selection_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import '../integration_test/support/lexicon_rollback_process_fixture.dart';
import 'support/lexicon_shadow_process_fixture.dart';

final _sqliteFull = isA<SqliteException>().having(
  (e) => e.resultCode,
  'primary code',
  SqlError.SQLITE_FULL,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final helper = Platform.environment['LEXICON_SQLITE_PAGE_LIMIT_LIBRARY'];
  late Directory root;
  late String source, legacyContent, ledger, job;

  Future<LexiconRuntimeSelectionV2> reopen() => LexiconRuntimeSelectionV2.open(
    root.path,
    initialDatabasePath: source,
    initialContentRoot: legacyContent,
    initialLegacyRehearsal: true,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lxc-');
    await File(p.join(root.path, '.practice-process-test')).create();
    legacyContent = (await Directory(
      p.join(root.path, 'legacy'),
    ).create()).path;
    final fixture = await createShadowProcessFixture(root.path);
    source = fixture['source'] as String;
    job = fixture['job'] as String;
    ledger = p.join(root.path, 'lexicon-runtime.sqlite');
    sealRollbackProcessDatabase(source);
  });
  tearDown(() => root.delete(recursive: true));

  for (final precreated in [false, true]) {
    test(
      'concurrent first open registers one selection (precreated: $precreated)',
      () async {
        if (precreated) await File(ledger).create(exclusive: true);
        final opened = await Future.wait([reopen(), reopen()]);
        for (final runtime in opened) {
          final selection = await runtime.openLocation();
          expect(selection.generation, 1);
          expect(selection.databasePath, source);
        }
        _inspectLedger(ledger, 1, 0);
      },
    );
  }

  test(
    'refuses to initialize a different database at the ledger path',
    () async {
      _edit(
        ledger,
        "CREATE TABLE unrelated(sentinel); INSERT INTO unrelated VALUES('kept')",
      );
      final before = await File(ledger).readAsBytes();
      await expectLater(reopen(), throwsStateError);
      expect(await File(ledger).readAsBytes(), before);
    },
  );

  test(
    'failed first initialization leaves the original database intact and can retry',
    () async {
      final bytes = await rollbackFileSha256(source);
      await _withPageLimit(
        helper!,
        ledger,
        () => expectLater(reopen(), throwsA(_sqliteFull)),
      );
      final db = sqlite3.open(ledger, mode: OpenMode.readOnly);
      try {
        expect(db.select('SELECT name FROM sqlite_master'), isEmpty);
        expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
      } finally {
        db.dispose();
      }
      final runtime = await reopen();
      final location = await runtime.openLocation();
      expect(location.generation, 1);
      expect(location.databasePath, source);
      expect(await rollbackFileSha256(source), bytes);
      _inspectLedger(ledger, 1, 0);
    },
    skip: helper == null ? 'set LEXICON_SQLITE_PAGE_LIMIT_LIBRARY' : false,
  );

  test(
    'a full adoption batch leaves exactly the prior committed prefix',
    () async {
      final area = await Directory(p.join(root.path, 'adoption-cap')).create();
      final meaning = ('word meaning ' * 8192).trimRight();
      final fixture = await createShadowProcessFixture(
        area.path,
        configureSource: (db) => db.isolatedConnection.execute(
          '''UPDATE word_fields SET field_value_json=? WHERE word_id=
             (SELECT max(id) FROM words) AND field_key='meaning' ''',
          [jsonEncode(meaning)],
        ),
      );
      final staging = fixture['job'] as String;
      final file = p.join(staging, 'application.sqlite');
      final original = fixture['source'] as String;
      final book = fixture['book'] as int;
      final ids = (fixture['ids'] as List).cast<int>();
      final before = await rollbackFileSha256(original);
      await expectLater(
        adoptLexiconShadowReferencesV2(
          staging,
          batchSize: 1,
          onBatch: (_, count) async {
            expect(count, 1);
            throw const _FirstBatchCommitted();
          },
        ),
        throwsA(isA<_FirstBatchCommitted>()),
      );
      final committed = await rollbackFileSha256(file);
      await _withPageLimit(
        helper!,
        file,
        () => expectLater(
          adoptLexiconShadowReferencesV2(staging, batchSize: 1),
          throwsA(_sqliteFull),
        ),
      );
      expect(await rollbackFileSha256(file), committed);
      final db = sqlite3.open(file, mode: OpenMode.readOnly);
      try {
        expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
        expect(db.select('PRAGMA foreign_key_check'), isEmpty);
        expect(
          db
              .select(
                'SELECT status,processed FROM v2_shadow_adoption_books WHERE old_book_id=?',
                [book],
              )
              .single
              .values,
          ['writing', 1],
        );
        expect(
          db.select('SELECT word_id FROM v2_app_word_refs').single['word_id'],
          ids.first,
        );
        expect(db.select('SELECT * FROM v2_mutations'), hasLength(2));
        expect(db.select('SELECT * FROM v2_active_content'), isEmpty);
      } finally {
        db.dispose();
      }
      await expectLater(
        AppDatabaseService.openIsolated(file),
        throwsStateError,
      );
      final resumed = <int>[];
      expect(
        (await adoptLexiconShadowReferencesV2(
          staging,
          batchSize: 1,
          onWord: resumed.add,
        )).adoptedWords,
        2,
      );
      expect(resumed, [ids.last]);
      final app = await AppDatabaseService.openIsolated(file);
      try {
        final catalog = await LexiconApplicationCatalogV2.open(
          app,
          p.join(staging, 'content'),
        );
        try {
          final word = app.getWordsLiteByIds(book, [ids.last]).single;
          expect(
            (await catalog.hydrate(
              word,
              fieldLabel: (key) => key,
            ))!.displayMeaning,
            meaning,
          );
        } finally {
          await catalog.close();
        }
      } finally {
        app.dispose();
      }
      expect(await rollbackFileSha256(original), before);
    },
    skip: helper == null ? 'set LEXICON_SQLITE_PAGE_LIMIT_LIBRARY' : false,
  );

  test(
    'a full forward and rollback receipt transaction can each retry once',
    () async {
      final runtime = await reopen();
      await resumeLexiconShadowAdoptionV2(job);
      final forward = await runtime.prepareForwardRehearsal(job);
      final forwardRequest = const Uuid().v4();
      final canonical = p.join(job, 'application.sqlite');
      _edit(
        ledger,
        'CREATE TABLE capacity_probe(generation INTEGER PRIMARY KEY, payload BLOB)',
      );
      _extendReceipt(ledger, 'runtime_rehearsal_forwards');
      await _withPageLimit(
        helper!,
        ledger,
        () => expectLater(
          runtime.confirmForwardRehearsal(forward, forwardRequest),
          throwsA(
            _sqliteFull.having(
              (e) => e.causingStatement,
              'forward write',
              contains('INSERT INTO runtime_rehearsal_forwards'),
            ),
          ),
        ),
      );
      _inspectLedger(ledger, 1, 0);
      expect((await (await reopen()).openLocation()).databasePath, source);
      expect(await rollbackFileSha256(source), forward.sourceSha256);
      expect(await rollbackFileSha256(canonical), forward.databaseSha256);
      expect(await runtime.confirmForwardRehearsal(forward, forwardRequest), 2);
      expect(await runtime.confirmForwardRehearsal(forward, forwardRequest), 2);
      final selected = await runtime.openLocation();
      expect(selected.databasePath, canonical);
      final app = await AppDatabaseService.openIsolated(canonical);
      try {
        app.setSetting('capacity-rehearsal', 'committed-after-forward');
      } finally {
        app.dispose();
      }
      sealRollbackProcessDatabase(canonical);
      final candidate = await createLexiconLegacyRollbackV2(
        legacyCheckpointPath: source,
        currentCheckpointPath: canonical,
        outputRoot: p.join(root.path, 'jobs'),
        fieldLabel: (key) => key,
      );
      final rollback = await runtime.prepareRollbackRehearsal(
        candidate.directory,
      );
      final rollbackRequest = const Uuid().v4();
      _extendReceipt(ledger, 'runtime_rehearsal_rollbacks');
      await _withPageLimit(
        helper,
        ledger,
        () => expectLater(
          runtime.confirmRollbackRehearsal(rollback, rollbackRequest),
          throwsA(
            _sqliteFull.having(
              (e) => e.causingStatement,
              'rollback write',
              contains('INSERT INTO runtime_rehearsal_rollbacks'),
            ),
          ),
        ),
      );
      _inspectLedger(ledger, 2, 1);
      expect((await (await reopen()).openLocation()).databasePath, canonical);
      expect(await rollbackFileSha256(canonical), rollback.sourceSha256);
      final rolledBack = p.join(candidate.directory, 'application.sqlite');
      expect(await rollbackFileSha256(rolledBack), rollback.databaseSha256);
      expect(
        await runtime.confirmRollbackRehearsal(rollback, rollbackRequest),
        3,
      );
      expect(
        await runtime.confirmRollbackRehearsal(rollback, rollbackRequest),
        3,
      );
      _inspectLedger(ledger, 3, 2);
      final restored = await (await reopen()).openLocation();
      expect(restored.databasePath, rolledBack);
      expect(restored.isRollbackRehearsal, isTrue);
      final db = sqlite3.open(rolledBack, mode: OpenMode.readOnly);
      try {
        expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
        expect(
          db
              .select(
                "SELECT value FROM settings WHERE key='capacity-rehearsal'",
              )
              .single['value'],
          'committed-after-forward',
        );
      } finally {
        db.dispose();
      }
      expect(await rollbackFileSha256(source), forward.sourceSha256);
      expect(await rollbackFileSha256(canonical), rollback.sourceSha256);
    },
    skip: helper == null ? 'set LEXICON_SQLITE_PAGE_LIMIT_LIBRARY' : false,
  );
}

class _FirstBatchCommitted implements Exception {
  const _FirstBatchCommitted();
}

void _edit(String path, String sql) {
  final db = sqlite3.open(path);
  try {
    db.execute(sql);
  } finally {
    db.dispose();
  }
}

void _extendReceipt(String path, String table) => _edit(path, '''
  CREATE TABLE $table(
    generation INTEGER PRIMARY KEY REFERENCES runtime_selections(generation),
    source_sha256 TEXT NOT NULL,manifest_sha256 TEXT NOT NULL);
  CREATE TRIGGER grow_$table BEFORE INSERT ON $table
  BEGIN INSERT INTO capacity_probe VALUES(NEW.generation, zeroblob(262144)); END;
''');

void _inspectLedger(String path, int generation, int requests) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    expect(
      db
          .select(
            'SELECT generation FROM runtime_selections ORDER BY generation',
          )
          .map((row) => row['generation']),
      Iterable<int>.generate(generation, (i) => i + 1),
    );
    expect(
      db.select(
        'SELECT request_id FROM runtime_selections WHERE request_id IS NOT NULL',
      ),
      hasLength(requests),
    );
    if (db
        .select("SELECT name FROM sqlite_master WHERE name='capacity_probe'")
        .isNotEmpty) {
      expect(
        db.select('SELECT generation FROM capacity_probe'),
        hasLength(requests),
      );
    }
  } finally {
    db.dispose();
  }
}

typedef _ConfigureNative =
    Void Function(Pointer<Utf8>, Pointer<Void>, Pointer<Void>);
typedef _Configure = void Function(Pointer<Utf8>, Pointer<Void>, Pointer<Void>);

Future<void> _withPageLimit(
  String library,
  String path,
  Future<void> Function() action,
) async {
  final caps = DynamicLibrary.open(library);
  final api = open.openSqlite();
  final entry = caps.lookup<Void>('lexicon_limit_database_pages');
  final configure = caps.lookupFunction<_ConfigureNative, _Configure>(
    'lexicon_configure_page_limit',
  );
  final cancel = api
      .lookupFunction<Int Function(Pointer<Void>), int Function(Pointer<Void>)>(
        'sqlite3_cancel_auto_extension',
      );
  final directory = await Directory(p.dirname(path)).resolveSymbolicLinks();
  final target = p.join(directory, p.basename(path)).toNativeUtf8();
  configure(
    target,
    api.lookup<Void>('sqlite3_db_filename'),
    api.lookup<Void>('sqlite3_exec'),
  );
  try {
    sqlite3.ensureExtensionLoaded(SqliteExtension(entry));
    try {
      await action();
    } finally {
      expect(cancel(entry), 1);
    }
  } finally {
    configure(nullptr, nullptr, nullptr);
    malloc.free(target);
  }
}

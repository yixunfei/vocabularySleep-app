import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory temp;
  late AppDatabaseService db;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('word_content_615_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => temp.path);
    AppLogService.instance.resetForTest();
    db = AppDatabaseService(WordbookImportService());
    await db.init();
  });
  tearDown(() async {
    db.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await temp.delete(recursive: true);
  });

  Future<int> seed(String name, {List<WordEntryPayload>? entries}) async {
    await db.importWordbook(
      sourcePath: 'custom:$name',
      name: name,
      entries: entries ?? [_richEntry()],
    );
    return db.getWordbooks().singleWhere((b) => b.path == 'custom:$name').id;
  }

  for (final deleteSource in [false, true]) {
    test(
      'merge retains all stored fields; delete source $deleteSource',
      () async {
        final source = await seed('source');
        final target = await seed('target', entries: []);
        final before = db.getWords(source).single.toPayload().toJsonMap();
        final result = db.mergeWordbooks(
          sourceWordbookId: source,
          targetWordbookId: target,
          deleteSourceAfterMerge: deleteSource,
        );
        expect(result.inserted, 1);
        expect(db.getWords(target).single.toPayload().toJsonMap(), before);
        expect(
          db.getWordbooks().any((book) => book.id == source),
          !deleteSource,
        );
      },
    );
  }

  test('incremental upsert preserves original fields and metadata', () async {
    final book = await seed('existing');
    final before = db.getWords(book).single;
    expect(
      db.upsertWord(
        book,
        const WordEntryPayload(
          word: 'alpha',
          entryUid: 'entry-alpha',
          fields: [WordFieldItem(key: 'extra', label: 'Extra', value: 'added')],
        ),
      ),
      isFalse,
    );
    final after = db.getWords(book).single;
    expect(after.id, before.id);
    for (final field in before.fields) {
      expect(
        after.fields.singleWhere((f) => f.key == field.key).toJsonMap(),
        field.toJsonMap(),
      );
    }
    expect(after.sourcePayloadJson, before.sourcePayloadJson);
    expect(after.sortIndex, before.sortIndex);
    expect(after.fields.any((f) => f.key == 'extra'), isTrue);
  });

  for (final batch in [false, true]) {
    test(
      'hydration matches complete table-backed read; batch $batch',
      () async {
        final book = await seed('hydrate');
        final expected = db.getWords(book).single;
        final actual = batch
            ? db.getFullWordsByIds([expected.id!])[expected.id]!
            : db.hydrateWordEntry(db.getWordsLite(book).single)!;
        expect(
          actual.toPayload().toJsonMap(),
          expected.toPayload().toJsonMap(),
        );
      },
    );
  }

  test(
    'merge preserves complete content across field batch boundaries',
    () async {
      final source = await seed(
        'many',
        entries: [
          for (var i = 0; i < 201; i++)
            _richEntry().copyWith(
              word: 'word_$i',
              entryUid: 'uid_$i',
              sortIndex: i,
            ),
        ],
      );
      final target = await seed('target', entries: []);
      final expected = db
          .getWords(source, limit: 201)
          .map((w) => w.toPayload().toJsonMap())
          .toList();
      final result = db.mergeWordbooks(
        sourceWordbookId: source,
        targetWordbookId: target,
        deleteSourceAfterMerge: true,
      );
      expect(result.inserted, 201);
      expect(
        db.getWords(target, limit: 201).map((w) => w.toPayload().toJsonMap()),
        expected,
      );
    },
  );

  test('overlapping merge retains source and target fields', () async {
    final source = await seed('source');
    final target = await seed(
      'target',
      entries: [
        _richEntry().copyWith(
          fields: const [
            WordFieldItem(
              key: 'story',
              label: 'Story',
              value: 'target only',
              style: WordFieldStyle(textHex: '#abcdef'),
            ),
          ],
        ),
      ],
    );
    final sourceBefore = db.getWords(source).single;
    final targetBefore = db.getWords(target).single;
    final result = db.mergeWordbooks(
      sourceWordbookId: source,
      targetWordbookId: target,
      deleteSourceAfterMerge: false,
    );
    final actual = db.getWords(target).single;
    expect(result.updated, 1);
    expect(actual.id, targetBefore.id);
    for (final field in [
      ...sourceBefore.fields,
      ...targetBefore.fields.where((f) => f.key == 'story'),
    ]) {
      expect(
        actual.fields.singleWhere((f) => f.key == field.key).toJsonMap(),
        field.toJsonMap(),
      );
    }
  });

  test('failed merge rolls back target content and keeps source', () async {
    final source = await seed('source');
    final target = await seed('target');
    final before = db.getWords(target).single.toPayload().toJsonMap();
    final sql = sqlite3.open(db.dbPath);
    try {
      sql.execute(
        'CREATE TRIGGER reject_merge BEFORE INSERT ON word_fields '
        'WHEN NEW.word_id IN (SELECT id FROM words WHERE wordbook_id=$target) '
        "BEGIN SELECT RAISE(ABORT, 'injected field failure'); END",
      );
      expect(
        () => db.mergeWordbooks(
          sourceWordbookId: source,
          targetWordbookId: target,
          deleteSourceAfterMerge: true,
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(db.getWords(target).single.toPayload().toJsonMap(), before);
      expect(db.getWords(source).single.toPayload().toJsonMap(), before);
      expect(sql.select('PRAGMA integrity_check').single.values.single, 'ok');
    } finally {
      sql.dispose();
    }
  });

  test('empty child table retains inline recovery fallback', () async {
    final book = await seed('fallback');
    final entry = db.getWords(book).single;
    final sql = sqlite3.open(db.dbPath);
    try {
      sql.execute('PRAGMA foreign_keys=ON');
      sql.execute('DELETE FROM word_fields WHERE word_id=?', [entry.id]);
    } finally {
      sql.dispose();
    }
    final expected = db.getWords(book).single.toPayload().toJsonMap();
    expect(db.hydrateWordEntry(entry)!.toPayload().toJsonMap(), expected);
    expect(
      db.getFullWordsByIds([entry.id!])[entry.id]!.toPayload().toJsonMap(),
      expected,
    );
  });
}

WordEntryPayload _richEntry() => const WordEntryPayload(
  word: 'alpha',
  entryUid: 'entry-alpha',
  schemaVersion: 'wordbook.v1',
  sortIndex: 17,
  sourcePayloadJson: '{"provider":"fixture","extra":42}',
  fields: [
    WordFieldItem(
      key: 'meaning',
      label: 'Meaning',
      value: 'first',
      style: WordFieldStyle(textHex: '#123456'),
      tags: ['retained'],
    ),
    WordFieldItem(
      key: 'examples',
      label: 'Examples',
      value: ['alpha example'],
      media: [
        WordFieldMediaItem(
          type: WordFieldMediaType.audio,
          source: 'local-example.mp3',
          label: 'Audio',
        ),
      ],
    ),
    WordFieldItem(key: 'etymology', label: 'Etymology', value: 'origin'),
    WordFieldItem(
      key: 'custom',
      label: 'Custom',
      value: {'detail': 'kept'},
      style: WordFieldStyle(backgroundHex: '#654321'),
    ),
  ],
);

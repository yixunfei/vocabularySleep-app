import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_legacy_materialization_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_user_store_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_writer_ownership.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_materialization_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_write_guard_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_audit_v2.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late AppDatabaseService app;
  late Database db;
  late int book, word, other, meaning;
  Map<String, Object?> audit() {
    db.execute('BEGIN');
    try {
      return auditLexiconShadowInputV2(db);
    } finally {
      db.execute('ROLLBACK');
    }
  }

  String digest() {
    db.execute('BEGIN');
    try {
      return archiveShadowLegacyWordV2(db, word, (_) {});
    } finally {
      db.execute('ROLLBACK');
    }
  }

  LexiconLegacyMaterializationV2 result({
    bool memory = true,
    List<String> tags = const ['b', 'a'],
    List<String> media = const ['voice'],
    bool extra = false,
  }) {
    const entryId = '11111111-1111-4111-8111-111111111111';
    final content = LexiconEntryV2.fromJson({
      'entry_id': entryId,
      'revision': '0' * 64,
      'lemma': 'restored edited',
      'language': 'en',
      'senses': [
        {
          'glosses': [
            {'language': 'zh', 'text': '更新后的释义'},
          ],
        },
      ],
      'extensions': {
        'source': {
          'fields': [
            {
              'key': 'meaning',
              'label': 'Meaning',
              'value': 'old',
              'style': {'textHex': '#abcdef'},
              'tags': tags,
              'media': [
                for (final source in media)
                  {
                    'type': 'audio',
                    'source': source,
                    'label': 'edited label',
                    'mimeType': 'audio/mpeg',
                  },
              ],
            },
            if (memory)
              {'key': 'memory', 'label': 'Memory', 'value': 'updated memory'},
            if (extra)
              {
                'key': 'custom_new',
                'label': 'Custom fixture',
                'value': 'new content',
              },
          ],
        },
      },
    });
    return materializeLexiconLegacyContentV2(
      content: content,
      binding: LexiconStudyBindingV2(
        word,
        '22222222-2222-4222-8222-222222222222',
        'book',
        'item',
        entryId,
        word,
      ),
      ordinal: 3,
      glossLanguage: 'zh',
      fieldLabel: (key) => key,
      resolveMedia: (ref) => WordFieldMediaItem.fromJsonMap(ref),
    );
  }

  void write(
    LexiconLegacyMaterializationV2 value, {
    String? expected,
    LexiconLegacyWriteScopeV2? scope,
  }) => app.writeLegacyMaterialization(
    wordbookId: book,
    expectedLegacySha256: expected ?? digest(),
    materialized: value,
    scope: scope,
  );
  List<List<Object?>> identities(String table) => db
      .select(
        'SELECT * FROM $table ORDER BY ${table == 'word_field_styles' ? 'word_field_id' : 'id'}',
      )
      .map((r) => r.values.toList())
      .toList();

  setUp(() async {
    root = await Directory.systemTemp.createTemp('field-restore-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => root.path,
        );
    AppLogService.instance.resetForTest();
    app = await AppDatabaseService.createIsolated(
      p.join(root.path, 'app.sqlite'),
    );
    db = app.isolatedConnection;
    book =
        db
                .select(
                  "SELECT id FROM wordbooks WHERE path='builtin:favorites'",
                )
                .single['id']
            as int;
    app.addWord(
      book,
      const WordEntryPayload(
        word: 'original',
        entryUid: 'old-copy',
        fields: [
          WordFieldItem(
            key: 'meaning',
            label: 'Meaning',
            value: 'old meaning',
            style: WordFieldStyle(textHex: '#123456'),
            tags: ['a', 'b'],
            media: [
              WordFieldMediaItem(
                type: WordFieldMediaType.audio,
                source: 'voice',
                label: 'original label',
              ),
            ],
          ),
          WordFieldItem(key: 'memory', label: 'Memory', value: 'old memory'),
        ],
      ),
    );
    word = db.select('SELECT id FROM words').single['id'] as int;
    meaning =
        db.select(
              "SELECT id FROM word_fields WHERE word_id=? AND field_key='meaning'",
              [word],
            ).single['id']
            as int;
    app.addWord(
      book,
      const WordEntryPayload(
        word: 'other',
        fields: [
          WordFieldItem(key: 'meaning', label: 'Meaning', value: 'untouched'),
        ],
      ),
    );
    other = db.select('SELECT max(id) AS n FROM words').single['n'] as int;
    db.execute('INSERT INTO progress(word_id,times_correct) VALUES(?,6)', [
      word,
    ]);
    db.execute("INSERT INTO notes(title,content) VALUES('private','keep')");
  });
  tearDown(() async {
    app.dispose();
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
    'standard scoped writes preserve other rows across repeated commits',
    () {
      db.execute(
        '''CREATE TABLE lexicon_rollback_study_items(
      word_id INTEGER PRIMARY KEY REFERENCES words(id),study_id TEXT NOT NULL);''',
      );
      db.execute(lexiconRollbackIdentityGuardSqlV2);
      final scope = app.prepareLegacyMaterializationScope();
      expect(scope, isNotNull);
      final untouched = db.select('SELECT * FROM words WHERE id=?', [
        other,
      ]).single;
      final notes = identities('notes');
      write(result(extra: true), scope: scope);
      write(
        result(memory: false, tags: ['a'], media: []),
        scope: scope,
      );
      expect(identities('notes'), notes);
      expect(
        db.select('SELECT * FROM words WHERE id=?', [other]).single,
        untouched,
      );
      expect(
        db.select('SELECT id FROM word_fields WHERE id=?', [
          meaning,
        ]).single['id'],
        meaning,
      );
      expect(db.select('SELECT tag FROM word_field_tags').single['tag'], 'a');
      expect(db.select('SELECT id FROM word_field_media'), isEmpty);
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      db.execute('BEGIN IMMEDIATE');
      try {
        scope!.verifyFinal(db, auditLexiconShadowInputV2(db));
      } finally {
        db.execute('ROLLBACK');
      }
    },
  );

  test('scoped writer rejects an unknown change from another connection', () {
    final scope = app.prepareLegacyMaterializationScope();
    expect(scope, isNotNull);
    final peer = sqlite3.open(app.dbPath);
    try {
      peer.execute(
        "UPDATE notes SET content='parallel owner' WHERE title='private'",
      );
    } finally {
      peer.dispose();
    }
    final snapshot = audit();
    expect(() => write(result(), scope: scope), throwsStateError);
    expect(audit(), snapshot);
  });

  test(
    'scoped writer rejects writes outside its own method on the connection',
    () {
      final scope = app.prepareLegacyMaterializationScope();
      expect(scope, isNotNull);
      db.execute(
        "UPDATE notes SET content='same connection' WHERE title='private'",
      );
      final snapshot = audit();
      expect(() => write(result(), scope: scope), throwsStateError);
      expect(audit(), snapshot);
    },
  );

  test('scoped writer refuses a temporary trigger added after review', () {
    final scope = app.prepareLegacyMaterializationScope();
    expect(scope, isNotNull);
    db.execute('''CREATE TEMP TRIGGER late_trigger AFTER UPDATE ON main.words
      BEGIN UPDATE notes SET content='unexpected'; END''');
    final snapshot = audit();
    expect(() => write(result(), scope: scope), throwsStateError);
    expect(audit(), snapshot);
  });

  for (final ddl in [
    "CREATE TRIGGER lexicon_rollback_identity_guard AFTER UPDATE ON words BEGIN UPDATE notes SET content='bad'; END",
    "CREATE TEMP TRIGGER temp_word_write AFTER UPDATE ON main.words BEGIN UPDATE notes SET content='bad'; END",
  ]) {
    test('unreviewed lexical trigger requires full protection: $ddl', () {
      db.execute(ddl);
      expect(app.prepareLegacyMaterializationScope(), isNull);
      final snapshot = audit();
      expect(() => write(result()), throwsStateError);
      expect(audit(), snapshot);
    });
  }

  test(
    'matching fields and children retain IDs, unknown typed cells and external FK relationships across reopen',
    () async {
      for (final table in [
        'words',
        'word_fields',
        'word_field_styles',
        'word_field_tags',
        'word_field_media',
      ]) {
        db.execute('ALTER TABLE $table ADD COLUMN private_blob BLOB');
        db.execute("UPDATE $table SET private_blob=x'00ff80'");
      }
      expect(app.prepareLegacyMaterializationScope(), isNull);
      final fieldIds = db
          .select('SELECT id,field_key FROM word_fields WHERE word_id=?', [
            word,
          ])
          .map((r) => r.values.toList())
          .toList();
      final tags = db
          .select('SELECT id,tag FROM word_field_tags ORDER BY id')
          .map((r) => r.values.toList())
          .toList();
      final media = db.select('SELECT id FROM word_field_media').single['id'];
      db.execute(
        'CREATE TABLE external_links(field_id INTEGER REFERENCES word_fields(id),tag_id INTEGER REFERENCES word_field_tags(id),media_id INTEGER REFERENCES word_field_media(id),value BLOB)',
      );
      db.execute("INSERT INTO external_links VALUES(?,?,?,x'01fe')", [
        meaning,
        tags.first.first,
        media,
      ]);
      final protected = identities('notes');
      final value = result();
      write(value);
      expect(
        db
            .select('SELECT id,field_key FROM word_fields WHERE word_id=?', [
              word,
            ])
            .map((r) => r.values.toList())
            .toList(),
        fieldIds,
      );
      expect(
        db
            .select('SELECT id,tag FROM word_field_tags ORDER BY id')
            .map((r) => r.values.toList())
            .toList(),
        tags,
      );
      expect(db.select('SELECT id FROM word_field_media').single['id'], media);
      expect(
        db
            .select('SELECT media_label FROM word_field_media')
            .single['media_label'],
        'edited label',
      );
      for (final table in [
        'words',
        'word_fields',
        'word_field_styles',
        'word_field_tags',
        'word_field_media',
      ]) {
        expect(
          db.select("SELECT 1 FROM $table WHERE hex(private_blob)!='00FF80'"),
          isEmpty,
        );
      }
      expect(
        db.select('SELECT times_correct FROM progress').single['times_correct'],
        6,
      );
      expect(identities('notes'), protected);
      final path = app.dbPath;
      app.dispose();
      app = await AppDatabaseService.openIsolated(path);
      db = app.isolatedConnection;
      final stored = app.hydrateWordEntry(
        app.getWordsLiteByIds(book, [word]).single,
      )!;
      expect(
        readLexiconLegacyMaterializationV2(
          payload: stored.toPayload(),
          localId: word,
        ).content.data,
        value.content.data,
      );
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test(
    'new fields and children get new IDs while removal of unreferenced known fields is exact',
    () {
      final oldTag = db
          .select("SELECT id FROM word_field_tags WHERE tag='a'")
          .single['id'];
      write(
        result(
          memory: false,
          tags: ['a', 'new'],
          media: ['voice', 'second'],
          extra: true,
        ),
      );
      expect(
        db.select("SELECT id FROM word_field_tags WHERE tag='a'").single['id'],
        oldTag,
      );
      expect(
        db.select(
          "SELECT 1 FROM word_fields WHERE word_id=? AND field_key='memory'",
          [word],
        ),
        isEmpty,
      );
      expect(
        db.select(
          "SELECT 1 FROM word_fields WHERE word_id=? AND field_key='custom_new'",
          [word],
        ),
        hasLength(1),
      );
      expect(
        db.select('SELECT count(*) AS n FROM word_field_media').single['n'],
        2,
      );
      expect(app.getWordsLiteByIds(book, [other]).single.word, 'other');
    },
  );

  test(
    'deleting a field with an unknown column rolls back rather than discarding its evidence',
    () {
      db.execute('ALTER TABLE word_fields ADD COLUMN opaque BLOB');
      db.execute(
        "UPDATE word_fields SET opaque=x'ff' WHERE field_key='memory' AND word_id=?",
        [word],
      );
      final before = audit();
      expect(() => write(result(memory: false)), throwsStateError);
      expect(audit(), before);
    },
  );

  test(
    'unknown FK cascade is detected and the entire transaction rolls back',
    () {
      final tag = db
          .select("SELECT id FROM word_field_tags WHERE tag='b'")
          .single['id'];
      db.execute(
        'CREATE TABLE custom_history(id INTEGER PRIMARY KEY,tag_id INTEGER REFERENCES word_field_tags(id) ON DELETE CASCADE)',
      );
      db.execute('INSERT INTO custom_history VALUES(1,?)', [tag]);
      expect(app.prepareLegacyMaterializationScope(), isNull);
      final before = audit();
      expect(() => write(result(tags: ['a'])), throwsStateError);
      expect(audit(), before);
    },
  );

  test('restricting FK prevents media deletion and keeps original state', () {
    db.execute(
      'CREATE TABLE custom_media(media_id INTEGER REFERENCES word_field_media(id))',
    );
    db.execute('INSERT INTO custom_media SELECT id FROM word_field_media');
    final before = audit();
    expect(() => write(result(media: [])), throwsA(isA<SqliteException>()));
    expect(audit(), before);
  });

  for (final mutation in [
    "UPDATE notes SET content='changed'",
    "UPDATE words SET meaning='changed' WHERE id=2",
    "UPDATE words SET search_word='corrupt search' WHERE id=1",
    "UPDATE sqlite_sequence SET seq=90000 WHERE name='word_fields'",
  ]) {
    test('trigger side effect is rejected: $mutation', () {
      db.execute(
        'CREATE TRIGGER hostile AFTER UPDATE ON word_fields BEGIN $mutation; END',
      );
      final before = audit();
      expect(() => write(result()), throwsStateError);
      expect(audit(), before);
    });
  }

  test('unknown target column mutation is detected', () {
    db.execute('ALTER TABLE word_fields ADD COLUMN extra INTEGER DEFAULT 7');
    db.execute(
      'CREATE TRIGGER mutate_extra AFTER UPDATE ON word_fields BEGIN UPDATE word_fields SET extra=9 WHERE id=NEW.id; END',
    );
    final before = audit();
    expect(() => write(result()), throwsStateError);
    expect(audit(), before);
  });

  test(
    'trigger cannot replace a retained field ID even when it repairs the sequence',
    () {
      db.execute(
        "CREATE TRIGGER replace_identity AFTER UPDATE ON word_fields WHEN NEW.field_key='memory' BEGIN UPDATE word_fields SET id=id+1000 WHERE id=NEW.id; UPDATE sqlite_sequence SET seq=(SELECT max(id) FROM word_fields) WHERE name='word_fields'; END",
      );
      final before = audit();
      expect(() => write(result()), throwsStateError);
      expect(audit(), before);
    },
  );

  test('trigger cannot remove a style row hidden by the inline style cache', () {
    db.execute(
      'CREATE TRIGGER remove_style AFTER UPDATE ON word_field_styles BEGIN DELETE FROM word_field_styles WHERE word_field_id=NEW.word_field_id; END',
    );
    final before = audit();
    expect(() => write(result()), throwsStateError);
    expect(audit(), before);
  });

  test(
    'duplicate normalized field or child identity is refused without choosing a winner',
    () {
      db.execute(
        "INSERT INTO word_fields(word_id,field_key,field_label,field_value_json) VALUES(?,'释义','duplicate','\"x\"')",
        [word],
      );
      var before = audit();
      expect(() => write(result()), throwsStateError);
      expect(audit(), before);
      db.execute("DELETE FROM word_fields WHERE field_key='释义'");
      db.execute(
        "INSERT INTO word_field_tags(word_field_id,tag) VALUES(?,'a')",
        [meaning],
      );
      before = audit();
      expect(() => write(result()), throwsStateError);
      expect(audit(), before);
    },
  );

  test(
    'stale source digest, writer ownership and v2 targets reject mutation',
    () {
      final value = result(), before = audit();
      expect(() => write(value, expected: '0' * 64), throwsStateError);
      expect(audit(), before);
      final owner = PracticeWriterOwnership.acquire(app.dbPath);
      try {
        expect(() => write(value), throwsA(isA<SqliteException>()));
      } finally {
        owner.close();
      }
      expect(audit(), before);
      db.execute('CREATE TABLE v2_content_meta(version INTEGER)');
      expect(() => write(value), throwsStateError);
    },
  );
}

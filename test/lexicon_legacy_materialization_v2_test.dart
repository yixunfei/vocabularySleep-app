import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_user_store_v2.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_materialization_v2.dart';

const entryId = '11111111-1111-4111-8111-111111111111';
const studyId = '22222222-2222-4222-8222-222222222222';
const binding = LexiconStudyBindingV2(1, studyId, 'book', 'item', entryId, 1);

LexiconEntryV2 content([Map<String, Object?> changes = const {}]) {
  final data = <String, Object?>{
    'entry_id': entryId,
    'revision': '0' * 64,
    'lemma': 'materialized',
    'language': 'en',
    'senses': [
      {
        'pos': 'noun',
        'glosses': [
          {'language': 'zh', 'text': '当前释义', 'rank': 0},
          {'language': 'en', 'text': 'current meaning', 'reviewed': false},
        ],
        'extensions': {'unknown': null},
      },
      {
        'pos': 'verb',
        'glosses': [
          {'language': 'zh', 'text': '第二义项'},
        ],
      },
    ],
    'forms': [
      {'kind': 'plural', 'text': 'materialized forms', 'custom': null},
    ],
    'relations': [
      {
        'type': 'related',
        'entry_id': '33333333-3333-4333-8333-333333333333',
        'confidence': 0,
      },
    ],
    'examples': [
      {
        'text': 'An edited example.',
        'translation': {'zh': '编辑后的例句'},
        'extra': false,
      },
    ],
    'pronunciations': [
      {
        'ipa': '/test/',
        'audio': {'source': 'ref:voice', 'optional': null},
      },
    ],
    'media': [
      {
        'type': 'image',
        'source': 'ref:image',
        'unknown': [0, false, null],
      },
    ],
    'style': {'unknown': null, 'padding': 0},
    'extensions': {
      'source': {
        'fields': [
          {
            'key': 'meaning',
            'label': 'Meaning fixture',
            'value': 'old display gloss',
            'style': {'textHex': '#123456'},
            'tags': ['keep'],
            'media': [],
          },
          {
            'key': 'memory',
            'label': 'Memory fixture',
            'value': 'line one\nline two',
            'tags': ['custom'],
          },
          {
            'key': 'custom_field',
            'label': 'Custom fixture',
            'value': r'C:\\folder\\name literal\n and "quoted"',
            'tags': ['zero'],
          },
        ],
      },
      'unknown': {
        'null': null,
        'false': false,
        'zero': 0,
        'empty': '',
        'list': [],
        'large': 9223372036854775807,
        'text': r'  literal\n\t\" and C:\folder\name  ',
      },
    },
    ...changes,
  };
  data['revision'] = lexiconContentRevisionV2(data);
  return LexiconEntryV2.fromJson(data);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('materialize-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => root.path,
        );
    AppLogService.instance.resetForTest();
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
    'complete canonical structure survives legacy sanitization and evidence roundtrip',
    () {
      final entry = content();
      final result = materializeLexiconLegacyContentV2(
        content: entry,
        binding: binding,
        ordinal: 7,
        glossLanguage: 'zh',
        fieldLabel: (key) => 'fixture $key',
      );
      expect(result.payload.word, entry.lemma);
      expect(
        result.payload.fields.singleWhere((f) => f.key == 'meaning').value,
        '当前释义\n第二义项',
      );
      expect(
        result.payload.sourcePayloadJson,
        sanitizeDisplayText(result.payload.sourcePayloadJson!),
      );
      final restored = readLexiconLegacyMaterializationV2(
        payload: result.payload,
        localId: 1,
      );
      expect(restored.content.data, entry.data);
      expect(restored.contentSha256, lexiconContentRevisionV2(entry.data));
      expect(restored.binding.toJson(), binding.toJson());
    },
  );

  test(
    'real legacy update, close and reopen retain identity, progress, markers and complete content',
    () async {
      final path = p.join(root.path, 'legacy.sqlite');
      var app = await AppDatabaseService.createIsolated(path);
      final db = app.isolatedConnection;
      final book =
          db
                  .select(
                    "SELECT id FROM wordbooks WHERE path='builtin:favorites'",
                  )
                  .single['id']
              as int;
      app.addWord(
        book,
        const WordEntryPayload(
          word: 'before',
          entryUid: 'old-copy',
          fields: [
            WordFieldItem(key: 'meaning', label: 'Meaning', value: 'before'),
          ],
        ),
      );
      final original = app.getWords(book).single;
      final actualBinding = LexiconStudyBindingV2(
        original.id!,
        studyId,
        'book',
        'item',
        entryId,
        original.id,
      );
      db.execute(
        'INSERT INTO progress(word_id,times_correct,familiarity) VALUES(?,5,0.75)',
        [original.id],
      );
      db.execute("INSERT INTO user_marks(word_id,type) VALUES(?,'important')", [
        original.id,
      ]);
      db.execute(
        "INSERT INTO word_memory_events(word_id,event_kind) VALUES(?,'remembered')",
        [original.id],
      );
      final entry = content();
      final materialized = materializeLexiconLegacyContentV2(
        content: entry,
        binding: actualBinding,
        ordinal: 7,
        glossLanguage: 'zh',
        fieldLabel: (key) => 'fixture $key',
      );
      app.updateWord(
        wordbookId: book,
        sourceWord: 'before',
        sourceWordId: original.id,
        payload: materialized.payload,
      );
      app.dispose();
      app = await AppDatabaseService.openIsolated(path);
      try {
        final word = app.getWords(book).single;
        expect(word.id, original.id);
        expect(word.entryUid, studyId);
        expect(word.word, 'materialized');
        expect(word.displayMeaning, contains('当前释义'));
        expect(
          word.toPayload().fields.map((f) => f.toJsonMap()).toList(),
          materialized.payload.fields.map((f) => f.toJsonMap()).toList(),
        );
        final restored = readLexiconLegacyMaterializationV2(
          payload: word.toPayload(),
          localId: word.id!,
        );
        expect(restored.content.data, entry.data);
        expect(
          app.isolatedConnection
              .select('SELECT times_correct,familiarity FROM progress')
              .single
              .values
              .toList(),
          [5, 0.75],
        );
        expect(
          app.isolatedConnection
              .select('SELECT word_id FROM user_marks')
              .single['word_id'],
          original.id,
        );
        expect(
          app.isolatedConnection
              .select('SELECT word_id FROM word_memory_events')
              .single['word_id'],
          original.id,
        );
        app.updateWord(
          wordbookId: book,
          sourceWord: word.word,
          sourceWordId: word.id,
          payload: WordEntryPayload(
            word: 'edited in legacy',
            fields: word.fields,
            entryUid: word.entryUid,
            sourcePayloadJson: word.sourcePayloadJson,
            schemaVersion: word.schemaVersion,
            sortIndex: word.sortIndex,
          ),
        );
        final changed = app.getWords(book).single;
        expect(
          () => readLexiconLegacyMaterializationV2(
            payload: changed.toPayload(),
            localId: changed.id!,
          ),
          throwsStateError,
        );
      } finally {
        app.dispose();
      }
    },
  );

  test(
    'post-rollback word and field edits invalidate the old canonical snapshot',
    () {
      final payload = materializeLexiconLegacyContentV2(
        content: content(),
        binding: binding,
        ordinal: 1,
        glossLanguage: 'zh',
        fieldLabel: (key) => key,
      ).payload;
      for (final changed in [
        payload.copyWith(word: 'new edit'),
        payload.copyWith(
          fields: [
            const WordFieldItem(
              key: 'meaning',
              label: 'meaning',
              value: 'new meaning',
            ),
          ],
        ),
        payload.copyWith(sortIndex: 2),
        payload.copyWith(rawContent: 'new independent raw content'),
      ]) {
        expect(
          () =>
              readLexiconLegacyMaterializationV2(payload: changed, localId: 1),
          throwsStateError,
        );
      }
    },
  );

  test(
    'cross-study and mismatched local identity cannot reuse the archive',
    () {
      final payload = materializeLexiconLegacyContentV2(
        content: content(),
        binding: binding,
        ordinal: 1,
        glossLanguage: 'en',
        fieldLabel: (key) => key,
      ).payload;
      expect(
        () => readLexiconLegacyMaterializationV2(payload: payload, localId: 2),
        throwsStateError,
      );
      expect(
        () => readLexiconLegacyMaterializationV2(
          payload: payload.copyWith(entryUid: 'other'),
          localId: 1,
        ),
        throwsStateError,
      );
      expect(
        () => materializeLexiconLegacyContentV2(
          content: content(),
          binding: const LexiconStudyBindingV2(
            1,
            studyId,
            'b',
            'i',
            '33333333-3333-4333-8333-333333333333',
            1,
          ),
          ordinal: 1,
          glossLanguage: 'en',
          fieldLabel: (key) => key,
        ),
        throwsArgumentError,
      );
    },
  );

  test('damaged and unsupported evidence is rejected', () {
    final payload = materializeLexiconLegacyContentV2(
      content: content(),
      binding: binding,
      ordinal: 1,
      glossLanguage: 'zh',
      fieldLabel: (key) => key,
    ).payload;
    final envelope = jsonDecode(payload.sourcePayloadJson!) as Map;
    envelope['sha256'] = '0' * 64;
    expect(
      () => readLexiconLegacyMaterializationV2(
        payload: payload.copyWith(sourcePayloadJson: jsonEncode(envelope)),
        localId: 1,
      ),
      throwsFormatException,
    );
    expect(
      () => readLexiconLegacyMaterializationV2(
        payload: payload.copyWith(sourcePayloadJson: '{}'),
        localId: 1,
      ),
      throwsFormatException,
    );
  });

  test(
    'escaped lemma and gloss persist stably while their exact canonical strings remain recoverable',
    () async {
      final entry = content({
        'lemma': r'  path\\nvalue  ',
        'senses': [
          {
            'glosses': [
              {'language': 'zh', 'text': r'  exact\\tgloss  '},
            ],
          },
        ],
      });
      final result = materializeLexiconLegacyContentV2(
        content: entry,
        binding: binding,
        ordinal: 1,
        glossLanguage: 'zh',
        fieldLabel: (key) => key,
      );
      final app = await AppDatabaseService.createIsolated(
        p.join(root.path, 'escaped.sqlite'),
      );
      try {
        final book =
            app.isolatedConnection
                    .select(
                      "SELECT id FROM wordbooks WHERE path='builtin:task'",
                    )
                    .single['id']
                as int;
        app.addWord(book, result.payload);
        final stored = app.getWords(book).single;
        expect(stored.word, result.payload.word);
        final read = readLexiconLegacyMaterializationV2(
          payload: stored.toPayload(),
          localId: stored.id!,
        );
        expect(read.content.data, entry.data);
      } finally {
        app.dispose();
      }
    },
  );

  test(
    'missing selected language refuses fallback and does not resolve media',
    () {
      var resolved = false;
      expect(
        () => materializeLexiconLegacyContentV2(
          content: content(),
          binding: binding,
          ordinal: 1,
          glossLanguage: 'ja',
          fieldLabel: (key) => key,
          resolveMedia: (_) {
            resolved = true;
            return null;
          },
        ),
        throwsStateError,
      );
      expect(resolved, isFalse);
    },
  );

  test(
    'effective edits retain their base revision and independently verified content digest',
    () {
      final base = content();
      final edited = LexiconEntryV2.fromJson({
        ...base.data,
        'lemma': 'new current content',
      });
      final result = materializeLexiconLegacyContentV2(
        content: edited,
        binding: binding,
        ordinal: 1,
        glossLanguage: 'en',
        fieldLabel: (key) => key,
      );
      final read = readLexiconLegacyMaterializationV2(
        payload: result.payload,
        localId: 1,
      );
      expect(read.content.revision, base.revision);
      expect(read.contentSha256, isNot(base.revision));
      expect(read.content.data, edited.data);
    },
  );

  test(
    'oversized canonical content and invalid ordinals reject materialization',
    () {
      final large = content({
        'extensions': {'unknown': 'x' * (4 * 1024 * 1024)},
      });
      expect(
        () => materializeLexiconLegacyContentV2(
          content: large,
          binding: binding,
          ordinal: 1,
          glossLanguage: 'zh',
          fieldLabel: (key) => key,
        ),
        throwsFormatException,
      );
      expect(
        () => materializeLexiconLegacyContentV2(
          content: content(),
          binding: binding,
          ordinal: 0,
          glossLanguage: 'zh',
          fieldLabel: (key) => key,
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'new canonical item can retain its explicit local identity without inventing a legacy origin',
    () {
      const newBinding = LexiconStudyBindingV2(
        73,
        studyId,
        'book',
        'new-item',
        entryId,
        null,
      );
      final result = materializeLexiconLegacyContentV2(
        content: content(),
        binding: newBinding,
        ordinal: 2,
        glossLanguage: 'zh',
        fieldLabel: (key) => key,
      );
      final read = readLexiconLegacyMaterializationV2(
        payload: result.payload,
        localId: 73,
      );
      expect(read.binding.localId, 73);
      expect(read.binding.legacyWordId, isNull);
    },
  );

  test(
    'visible legacy media needs explicit resolution while the full original reference remains archived',
    () {
      final entry = content({
        'extensions': {
          'source': {
            'fields': [
              {
                'key': 'meaning',
                'value': 'old',
                'label': 'Meaning',
                'media': [
                  {
                    'type': 'audio',
                    'source': 'unresolved:voice',
                    'extra': true,
                  },
                ],
              },
            ],
          },
        },
      });
      expect(
        () => materializeLexiconLegacyContentV2(
          content: entry,
          binding: binding,
          ordinal: 1,
          glossLanguage: 'zh',
          fieldLabel: (key) => key,
        ),
        throwsStateError,
      );
      final result = materializeLexiconLegacyContentV2(
        content: entry,
        binding: binding,
        ordinal: 1,
        glossLanguage: 'zh',
        fieldLabel: (key) => key,
        resolveMedia: (_) => const WordFieldMediaItem(
          type: WordFieldMediaType.audio,
          source: 'frozen/voice',
          label: 'fixture',
        ),
      );
      expect(
        result.payload.fields
            .singleWhere((f) => f.key == 'meaning')
            .media
            .single
            .source,
        'frozen/voice',
      );
      expect(
        readLexiconLegacyMaterializationV2(
          payload: result.payload,
          localId: 1,
        ).content.data,
        entry.data,
      );
    },
  );
}

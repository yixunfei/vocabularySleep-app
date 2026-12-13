import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_legacy_conversion_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_user_store_v2.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_archive_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_legacy_conversion_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_audit_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_word_projection_v2.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late AppDatabaseService app;
  late Database db;
  late int book, word, meaning, custom;
  late LexiconEntryV2 upstream;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  (List<String>, String) archive() {
    final records = <String>[];
    db.execute('BEGIN');
    try {
      return (records, archiveShadowLegacyWordV2(db, word, records.add));
    } finally {
      db.execute('ROLLBACK');
    }
  }

  String hash(List<String> records) =>
      sha256.convert(utf8.encode('${records.join('\n')}\n')).toString();
  LexiconLegacyConversionV2 convert({
    String language = 'de',
    LexiconEntryV2? base,
  }) {
    final (records, sha) = archive();
    return convertLexiconLegacyWordV2(
      records: records,
      expectedLegacySha256: sha,
      oldWordId: word,
      oldBookId: book,
      upstream: base ?? upstream,
      glossLanguage: language,
    );
  }

  void value(int id, Object? value) => db.execute(
    'UPDATE word_fields SET field_value_json=? WHERE id=?',
    [jsonEncode(value), id],
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('legacy-conversion-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => root.path);
    AppLogService.instance.resetForTest();
    app = await AppDatabaseService.createIsolated(
      p.join(root.path, 'app.sqlite'),
    );
    db = app.isolatedConnection;
    book = app.createWordbook('legacy');
    app.addWord(
      book,
      const WordEntryPayload(
        word: 'private lemma',
        fields: [
          WordFieldItem(
            key: 'meaning',
            label: 'meaning label',
            value: ['Geschenk', 'Gabe'],
            style: WordFieldStyle(accentHex: '#123456'),
            tags: ['private-tag'],
            media: [
              WordFieldMediaItem(
                type: WordFieldMediaType.audio,
                source: 'file:voice.mp3',
                label: 'voice',
              ),
            ],
          ),
          WordFieldItem(key: 'custom', label: 'custom label', value: 'custom'),
        ],
      ),
    );
    word = app.getWordsLite(book).single.id!;
    meaning =
        db
                .select("SELECT id FROM word_fields WHERE field_key='meaning'")
                .single['id']
            as int;
    custom =
        db
                .select("SELECT id FROM word_fields WHERE field_key='custom'")
                .single['id']
            as int;
    value(custom, {
      'unknown': [null, false, 0, 9007199254740993],
      'text': '  keep  ',
    });
    db.execute('ALTER TABLE words ADD COLUMN private_extra');
    db.execute(
      "UPDATE words SET private_extra=x'00ff',extension_json=CAST(x'80' AS TEXT)",
    );
    final base = <String, Object?>{
      'entry_id': '11111111-1111-4111-8111-111111111111',
      'lemma': 'source lemma',
      'language': 'en',
      'senses': [
        {
          'glosses': [
            {'language': 'de', 'text': 'source meaning'},
          ],
        },
      ],
      'examples': [
        {'text': 'source-only example'},
      ],
      'extensions': {'sourceOnly': true},
    };
    upstream = LexiconEntryV2.fromJson({
      ...base,
      'revision': lexiconContentRevisionV2(base),
    });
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
    'captures current content, exact opaque cells and metadata without changing source base',
    () {
      final original = upstream.toJson();
      final before = archive();
      final result = convert();
      expect(result.current.lemma, 'private lemma');
      expect(result.current.glossesFor('de'), ['Geschenk', 'Gabe']);
      expect(result.current.glossesFor('zh'), isEmpty);
      expect(result.mediaReferences, 1);
      expect(
        result.operations.any(
          (op) => op.path.single == 'examples' && op.operation == 'clear',
        ),
        true,
      );
      final extensions = result.current.data['extensions'] as Map;
      final fields = (extensions['source'] as Map)['fields'] as List;
      final unknown =
          (fields.singleWhere((f) => f['key'] == 'custom') as Map)['value']
              as Map;
      expect(unknown['unknown'], [null, false, 0, 9007199254740993]);
      final rows = (extensions['legacy_storage'] as Map)['rows'] as List;
      final wordValues =
          (rows.singleWhere((r) => r['table'] == 'words') as Map)['values']
              as Map;
      expect(wordValues['private_extra'], ['blob', 'AP8=']);
      expect(wordValues['extension_json'], ['text', 'gA==']);
      expect(wordValues.containsKey('source_payload_json'), true);
      expect(
        rows.any((r) => (r['values'] as Map).containsKey('field_value_json')),
        true,
      );
      final replay = LexiconOverlayV2.resolve(
        base: upstream,
        upstream: upstream,
        operations: result.operations,
      );
      expect(replay.entry.data, result.current.data);
      expect(result.contentSha256, lexiconContentRevisionV2(replay.entry.data));
      expect(replay.conflicts, isEmpty);
      expect(upstream.toJson(), original);
      expect(archive().$2, before.$2);
      expect(jsonEncode(result.current.data), contains('9007199254740993'));
    },
  );

  test(
    'projection retains meaning style, tags and resolved media with canonical language selection',
    () {
      final result = convert();
      final fields = LexiconWordProjectionV2.presentationFields(
        result.current,
        'de',
        (key) => 'label:$key',
        (raw) => WordFieldMediaItem.fromJsonMap(raw),
      );
      final gloss = fields.singleWhere((f) => f.key == 'meaning');
      expect(gloss.value, ['Geschenk', 'Gabe']);
      expect(gloss.tags, ['private-tag']);
      expect(gloss.style.accentHex, '#123456');
      expect(gloss.media.single.source, 'file:voice.mp3');
      var missingLanguageMedia = 0;
      expect(
        LexiconWordProjectionV2.presentationFields(
          result.current,
          'fr',
          (k) => k,
          (raw) {
            missingLanguageMedia++;
            return WordFieldMediaItem.fromJsonMap(raw);
          },
        ).where((f) => f.key == 'meaning'),
        isEmpty,
      );
      expect(missingLanguageMedia, 0);
    },
  );

  test(
    'explicit language glosses keep their metadata and future source conflicts preserve captured values',
    () {
      value(meaning, [
        {'language': 'de', 'text': 'Gabe', 'register': 'private'},
        {'language': 'fr', 'text': 'cadeau'},
      ]);
      final result = convert();
      expect(result.current.glossesFor('de'), ['Gabe']);
      expect(result.current.glossesFor('fr'), ['cadeau']);
      expect(
        ((result.current.senses.first as Map)['glosses'] as List)
            .first['register'],
        'private',
      );
      final newer = {
        ...upstream.data,
        'lemma': 'new source',
        'senses': [
          {
            'glosses': [
              {'language': 'de', 'text': 'new gloss'},
            ],
          },
        ],
      };
      newer['revision'] = lexiconContentRevisionV2(newer);
      final resolved = LexiconOverlayV2.resolve(
        base: upstream,
        upstream: LexiconEntryV2.fromJson(newer),
        operations: result.operations,
      );
      expect(resolved.entry.lemma, 'private lemma');
      expect(resolved.entry.glossesFor('de'), ['Gabe']);
      expect(
        resolved.conflicts.map((c) => c.path.first),
        containsAll(['lemma', 'senses']),
      );
    },
  );

  test(
    'field ordering, normalized keys and overridden style evidence remain traceable',
    () {
      db.execute('UPDATE word_fields SET sort_order=-1 WHERE id=?', [custom]);
      db.execute(
        "UPDATE word_fields SET field_key='Meaning',style_json='{\"accentHex\":\"#abcdef\",\"unknown\":false}' WHERE id=?",
        [meaning],
      );
      final result = convert();
      final ext = result.current.data['extensions'] as Map;
      final fields = (ext['source'] as Map)['fields'] as List;
      expect(fields.first['key'], 'custom');
      expect(fields.last['style']['accentHex'], '#123456');
      final rows = (ext['legacy_storage'] as Map)['rows'] as List;
      expect(
        rows.any((r) => (r['values'] as Map).containsKey('field_key')),
        true,
      );
      expect(
        rows.any((r) => (r['values'] as Map).containsKey('style_json')),
        true,
      );
    },
  );

  test('fallback uses declared language without inventing missing content', () {
    db.execute('DELETE FROM word_fields');
    db.execute("UPDATE words SET meaning=NULL,primary_gloss='Gabe'");
    expect(convert().current.glossesFor('de'), ['Gabe']);
    db.execute("UPDATE words SET primary_gloss=''");
    expect(convert, throwsFormatException);
  });

  for (final problem in [
    'ambiguous_gloss',
    'invalid_json',
    'display_bytes',
    'media',
    'number',
    'surrogate',
    'language',
    'base',
  ]) {
    test('rejects $problem without declaring conversion complete', () {
      switch (problem) {
        case 'ambiguous_gloss':
          value(meaning, {'unknown': 'text'});
        case 'invalid_json':
          db.execute("UPDATE word_fields SET field_value_json='{' WHERE id=?", [
            custom,
          ]);
        case 'display_bytes':
          db.execute("UPDATE words SET word=CAST(x'80' AS TEXT)");
        case 'media':
          db.execute("UPDATE word_field_media SET media_type='unknown'");
        case 'number':
          db.execute(
            "UPDATE word_fields SET field_value_json='9223372036854775809' WHERE id=?",
            [custom],
          );
        case 'surrogate':
          db.execute('UPDATE word_fields SET field_value_json=? WHERE id=?', [
            r'"\ud800"',
            custom,
          ]);
        case 'language':
          break;
        case 'base':
          break;
      }
      expect(
        () => convert(
          language: problem == 'language' ? '?' : 'de',
          base: problem == 'base'
              ? LexiconEntryV2.fromJson({
                  ...upstream.data,
                  'lemma': 'changed bytes',
                })
              : null,
        ),
        throwsFormatException,
      );
    });
  }

  test(
    'digest, old IDs, missing tables and malformed typed records are rejected',
    () {
      final (records, sha) = archive();
      for (final pair in [(word + 1, book), (word, book + 1)]) {
        expect(
          () => convertLexiconLegacyWordV2(
            records: records,
            expectedLegacySha256: sha,
            oldWordId: pair.$1,
            oldBookId: pair.$2,
            upstream: upstream,
            glossLanguage: 'de',
          ),
          throwsFormatException,
        );
      }
      expect(
        () => LexiconLegacyArchiveV2.read(records, '0' * 64),
        throwsFormatException,
      );
      final missing = records.sublist(0, 2);
      expect(
        () => LexiconLegacyArchiveV2.read(missing, hash(missing)),
        throwsFormatException,
      );
      final broken = List<String>.of(records);
      final row = jsonDecode(broken[1]) as List;
      row[0] = ['integer', '001'];
      broken[1] = jsonEncode(row);
      expect(
        () => LexiconLegacyArchiveV2.read(broken, hash(broken)),
        throwsFormatException,
      );
    },
  );

  test(
    'oversized effective content refuses conversion rather than dropping raw evidence',
    () {
      value(custom, 'x' * 2000000);
      expect(convert, throwsFormatException);
    },
  );

  test(
    'captured overlay persists and reopens with the original local learning ID',
    () {
      final result = convert();
      final path = p.join(root.path, 'isolated-users.sqlite');
      var target = sqlite3.open(path);
      try {
        target.execute('PRAGMA foreign_keys=ON');
        final store = LexiconUserStoreV2(target);
        final binding = store.ensureStudyItem(
          bookId: '22222222-2222-4222-8222-222222222222',
          bookItemId: '33333333-3333-4333-8333-333333333333',
          entryId: upstream.entryId,
          legacyWordId: word,
        );
        expect(binding.localId, word);
        store.saveOverlay(
          studyId: binding.studyId,
          base: upstream,
          operations: result.operations,
          expectedVersion: 0,
          eventId: 'captured-legacy',
        );
        store.saveOverlay(
          studyId: binding.studyId,
          base: upstream,
          operations: result.operations,
          expectedVersion: 0,
          eventId: 'captured-legacy',
        );
        expect(store.overlayVersion(binding.studyId), 1);
        target.dispose();
        target = sqlite3.open(path);
        target.execute('PRAGMA foreign_keys=ON');
        final restored = LexiconUserStoreV2(
          target,
        ).resolve(binding.studyId, upstream);
        expect(restored.resolution.entry.data, result.current.data);
        expect(restored.resolution.conflicts, isEmpty);
        expect(
          target
              .select('SELECT local_id,legacy_word_id FROM v2_study_items')
              .single
              .values
              .toList(),
          [word, word],
        );
      } finally {
        target.dispose();
      }
    },
  );

  test(
    'nullable field ordering stays explicit and a single malformed child order is rejected',
    () {
      db.execute('UPDATE word_fields SET sort_order=NULL WHERE id=?', [custom]);
      final ext = convert().current.data['extensions'] as Map;
      expect(((ext['source'] as Map)['fields'] as List).first['key'], 'custom');
      db.execute("UPDATE word_field_tags SET sort_order='ambiguous'");
      expect(convert, throwsFormatException);
    },
  );

  test(
    'explicit Chinese meaning keys are not relabeled as the requested book language',
    () {
      db.execute("UPDATE word_fields SET field_key='meanings_zh' WHERE id=?", [
        meaning,
      ]);
      value(meaning, ['礼物']);
      final converted = convert(language: 'de');
      expect(converted.current.glossesFor('zh'), ['礼物']);
      expect(converted.current.glossesFor('de'), isEmpty);
    },
  );
}

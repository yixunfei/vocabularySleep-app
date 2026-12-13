import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';
import 'package:vocabulary_sleep_app/src/models/play_config.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_user_store_v2.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_content_policy.dart';
import 'package:vocabulary_sleep_app/src/services/learning/practice_session_engine.dart';
import 'package:vocabulary_sleep_app/src/services/learning/question_generator.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_content_worker_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_package_installer_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_word_projection_v2.dart';

void main() {
  late Database db;
  late LexiconUserStoreV2 store;
  late LexiconEntryV2 entry;
  late LexiconStudyBindingV2 binding;

  setUp(() {
    db = sqlite3.openInMemory();
    db.execute('PRAGMA foreign_keys=ON');
    store = LexiconUserStoreV2(db);
    final raw = <String, Object?>{
      'entry_id': '11111111-1111-4111-8111-111111111111',
      'lemma': 'gift',
      'language': 'en',
      'senses': [
        {
          'pos': 'noun',
          'glosses': [
            {'language': 'zh', 'text': '礼物'},
            {'language': 'fr', 'text': 'cadeau'},
          ],
        },
      ],
      'pronunciations': [
        {'ipa': '/ɡɪft/', 'accent': 'en-GB'},
      ],
      'examples': [
        {
          'text': 'A gift.',
          'language': 'en',
          'translations': {'fr': 'Un cadeau.'},
        },
      ],
      'media': [
        {'source': 'file:///private/source.png', 'unknown': false},
      ],
      'extensions': {
        'source': {
          'fields': [
            {
              'key': 'custom',
              'label': 'source label',
              'value': [false, 0, null],
              'style': {'backgroundHex': '#123456', 'unknown': 'keep'},
              'media': [
                {'type': 'audio', 'source': 'asset:sample.mp3'},
              ],
            },
            {
              'key': 'meaning',
              'label': 'source meaning',
              'value': 'wrong-language display copy',
              'style': {'borderHex': '#abcdef'},
            },
          ],
          'notes': {'roots': 'source root'},
          'unknown': {'blank': '', 'nil': null},
        },
      },
    };
    raw['revision'] = lexiconContentRevisionV2(raw);
    entry = LexiconEntryV2.fromJson(raw);
    binding = store.ensureStudyItem(
      bookId: 'book',
      bookItemId: 'item-1',
      entryId: entry.entryId,
      legacyWordId: 42,
    );
  });
  tearDown(() => db.dispose());

  LexiconWordProjectionV2 project({
    String language = 'zh',
    LexiconStudyBindingV2? item,
    LexiconEntryV2? content,
    LexiconMediaResolverV2? media,
  }) {
    final selected = item ?? binding;
    return LexiconWordProjectionV2.fromView(
      view: store.resolve(selected.studyId, content ?? entry),
      binding: selected,
      wordbookId: 7,
      ordinal: 1,
      glossLanguage: language,
      packageId: List.filled(64, 'b').join(),
      fieldLabel: (key) => 'label:$key',
      resolveMedia: media,
    );
  }

  test(
    'keeps complete canonical data while projecting selected language and source presentation',
    () {
      final projected = project(
        language: 'fr',
        media: (raw) => WordFieldMediaItem.fromJsonMap(raw),
      );
      expect(projected.content.data, entry.data);
      expect(projected.word.id, 42);
      expect(projected.word.entryUid, binding.studyId);
      expect(projected.word.displayMeaning, 'cadeau');
      expect(projected.cacheKey, isNot(project(language: 'zh').cacheKey));
      expect(projected.word.primaryMeaningField!.style.borderHex, '#abcdef');
      expect(projected.word.displayExamples, ['A gift.']);
      final custom = projected.word.fields.singleWhere(
        (field) => field.key == 'custom',
      );
      expect(custom.value, ['false', '0']);
      expect(custom.style.backgroundHex, '#123456');
      expect(custom.media.single.source, 'asset:sample.mp3');
      final source =
          (projected.content.data['extensions'] as Map)['source'] as Map;
      expect((source['fields'] as List).first['value'], [false, 0, null]);
      expect(
        ((source['fields'] as List).first['style'] as Map)['unknown'],
        'keep',
      );
      final locator = jsonDecode(projected.word.sourcePayloadJson!) as Map;
      expect(locator['book_item_id'], binding.bookItemId);
      expect(locator['revision'], entry.revision);
      expect(locator.containsKey('senses'), isFalse);
      expect(
        projected.word.sourcePayloadJson!.length,
        lessThan(entry.toJson().length),
      );
    },
  );

  test(
    'missing requested meaning stays missing and media needs explicit resolution',
    () {
      final projected = project(language: 'ja');
      expect(projected.word.displayMeaning, isEmpty);
      expect(projected.word.summaryMeaningText, isEmpty);
      expect(projected.word.fields.expand((field) => field.media), isEmpty);
      expect(projected.content.data['media'], isNotEmpty);
      final policy = PracticeContentPolicy([projected.word]);
      expect(
        policy.gap(projected.word, PracticeQuestionType.meaningChoice),
        PracticeContentGap.meaning,
      );
      expect(
        policy.gap(projected.word, PracticeQuestionType.spelling),
        PracticeContentGap.meaning,
      );
    },
  );

  test('uses spreadsheet IPA when richer pronunciation fields are absent', () {
    List<String> displayed(
      Map<String, Object?> source, {
      bool canonical = false,
    }) {
      final raw = <String, Object?>{
        ...entry.data,
        'extensions': {'source': source},
      };
      if (!canonical) raw.remove('pronunciations');
      raw['revision'] = lexiconContentRevisionV2(raw);
      return project(content: LexiconEntryV2.fromJson(raw)).word.fields
          .singleWhere((field) => field.key == 'pronunciations')
          .asList();
    }

    expect(displayed({'ipa_uk': '[riːd]', 'ipa_us': '[red]'}), [
      '[riːd]',
      '[red]',
    ]);
    expect(displayed({'ipa_uk': null, 'ipa_us': '[red]'}), ['[red]']);
    expect(displayed({'ipa_uk': '[red]', 'ipa_us': '[red]'}), ['[red]']);
    expect(displayed({'ipa_uk': '[red]', 'phonetic': '[riːd]'}), ['[riːd]']);
    expect(displayed({'ipa_uk': '[red]'}, canonical: true), ['/ɡɪft/']);
  });

  test(
    'overlay changes cache revision without merging occurrence study identities',
    () {
      final repeated = store.ensureStudyItem(
        bookId: 'book',
        bookItemId: 'item-2',
        entryId: entry.entryId,
      );
      final before = project();
      store.saveOverlay(
        studyId: binding.studyId,
        base: entry,
        operations: [
          LexiconOverlayOp.set(['lemma'], 'present'),
        ],
        expectedVersion: 0,
        eventId: 'edit',
      );
      final edited = project();
      final other = project(item: repeated);
      expect(edited.word.word, 'present');
      expect(other.word.word, 'gift');
      expect(edited.word.stableIdentityKey, before.word.stableIdentityKey);
      expect(edited.cacheRevision, isNot(before.cacheRevision));
      expect(
        other.word.stableIdentityKey,
        isNot(edited.word.stableIdentityKey),
      );
      expect(other.word.id, isNot(edited.word.id));
      final restored = WordEntry.fromJsonMap(edited.word.toJsonMap());
      expect(restored.sourcePayloadJson, edited.word.sourcePayloadJson);
      expect(restored.stableIdentityKey, edited.word.stableIdentityKey);
    },
  );

  test(
    'existing playback builder consumes actual text instead of structured pronunciation objects',
    () {
      final projected = project();
      final queue = buildPlayQueue(
        projected.word,
        PlayConfig.defaults.copyWith(
          repeats: {'word': 1, 'meaning': 1, 'pronunciations': 1, 'example': 1},
          overallRepeat: 1,
        ),
      );
      final texts = queue.map((unit) => unit.text).toList();
      expect(texts, containsAll(['gift', '礼物', '/ɡɪft/', 'A gift.']));
      expect(
        texts.any(
          (text) => text.contains('{ipa') || text.contains('wrong-language'),
        ),
        isFalse,
      );
    },
  );

  test(
    'practice engine records repeated content against separate stable study rows',
    () {
      final repeated = store.ensureStudyItem(
        bookId: 'book',
        bookItemId: 'item-2',
        entryId: entry.entryId,
      );
      final first = project().word;
      final second = project(item: repeated).word;
      final engine = DefaultPracticeSessionEngine.start(
        sessionId: 'v2',
        words: [first, second],
      );
      engine.submitAnswer(
        question: engine.snapshot.currentQuestion!,
        remembered: true,
      );
      engine.pause();
      final restored = DefaultPracticeSessionEngine.restore(engine.snapshot);
      restored.resume();
      restored.submitAnswer(
        question: restored.snapshot.currentQuestion!,
        remembered: false,
      );
      expect(restored.snapshot.answers.map((answer) => answer.wordId), [
        first.id,
        second.id,
      ]);
      expect(restored.snapshot.isCompleted, isTrue);
    },
  );

  final actual = Directory(
    'build/wordbook_pipeline_631/new_concept_occurrences_package',
  );
  test(
    'real installed content reaches existing four-mode policy and playback construction',
    () async {
      final root = await Directory.systemTemp.createTemp('lexicon-consumer-');
      LexiconContentWorkerV2? worker;
      try {
        final installer = await LexiconPackageInstallerV2.open(
          db,
          p.join(root.path, 'content'),
        );
        final selected = await installer.install(
          actual.absolute.path,
          expectedGeneration: 0,
        );
        worker = await LexiconContentWorkerV2.open(selected);
        final page = await worker.page(limit: 60);
        final details = await worker.details([
          for (final item in page)
            LexiconEntryRefV2(item.entryId, item.revision),
        ]);
        final words = <WordEntry>[];
        for (var index = 0; index < page.length; index++) {
          final item = page[index];
          final bound = store.ensureStudyItem(
            bookId: selected.bookId,
            bookItemId: item.itemId,
            entryId: item.entryId,
          );
          words.add(
            LexiconWordProjectionV2.fromView(
              view: store.resolve(bound.studyId, details[index]!),
              binding: bound,
              wordbookId: 8,
              ordinal: item.ordinal,
              glossLanguage: 'zh',
              packageId: selected.packageId,
              fieldLabel: (key) => key,
            ).word,
          );
        }
        final policy = PracticeContentPolicy(words);
        const generator = DefaultQuestionGenerator();
        for (final word in words) {
          for (final preferred in PracticeQuestionType.values) {
            final type = generator.typeFor(word, preferred: preferred);
            expect(policy.gap(word, type), isNull);
          }
          expect(policy.meaningOptions(word), contains(word.displayMeaning));
          expect(matchesPracticeSpelling(word.word, word.word), isTrue);
          expect(buildPlayQueue(word, PlayConfig.defaults), isNotEmpty);
        }
        expect(words, hasLength(60));
      } finally {
        await worker?.close();
        await root.delete(recursive: true);
      }
    },
    skip: !actual.existsSync()
        ? 'Local validated Python package unavailable'
        : false,
  );
}

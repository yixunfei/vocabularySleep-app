import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/learning/local_reading_template.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_generation.dart';

const _vocabulary = {
  'en': [('platform', '站台'), ('delay', '延误'), ('announce', '宣布')],
  'ja': [('駅', '车站'), ('切符', '车票')],
  'zh': [('站台', 'train platform'), ('晚点', 'to run late')],
};

const _evidenceClues = {
  'en': {
    ReadingGenre.story: ('different platform', 'number on her ticket'),
    ReadingGenre.practical: ('platform four', 'service desk'),
    ReadingGenre.email: ('ticket office at 9:30', 'main entrance'),
    ReadingGenre.instructions: ('departure board', 'compare their numbers'),
  },
  'ja': {
    ReadingGenre.story: ('係の人が切符を届けて', '後ろに並んでいた乗客'),
    ReadingGenre.practical: ('東口のそば', '改札横の呼び出しボタン'),
    ReadingGenre.email: ('十時に駅の東口', '東口を入ってすぐの売店'),
    ReadingGenre.instructions: ('入口の券売機', '反対側から出てきます'),
  },
  'zh': {
    ReadingGenre.story: ('三号站台会合', '核对车次'),
    ReadingGenre.practical: ('三号站台等候', '原车票到一楼服务台'),
    ReadingGenre.email: ('车站东门等我', '南门里的问询处'),
    ReadingGenre.instructions: ('站台号码', '留在候车厅'),
  },
};

void main() {
  test(
    'dictionary reading preserves recognized forms in the original example',
    () {
      const example = 'They WAITED by the door and are still waiting.';
      const entry = WordEntry(
        id: 12,
        wordbookId: 2,
        word: 'wait',
        meaning: 'stay until an event',
        examples: ['The waitingroom sign was missing.', example],
      );
      final sense = StudySenseSnapshot.fromEntry(
        entry,
        language: 'en-GB',
      ).single;
      expect(sense.example, example);
      expect(sense.maskedExample, 'They … by the door and are still ….');

      final material = generateLocalReading(_generation('en-GB', [sense]))!;
      final passage = material.paragraphs.single;
      expect(material.source, ReadingMaterialSource.dictionary);
      expect(material.language, 'en-GB');
      expect(material.targets.single.key, sense.key);
      expect(material.targets.single.wordId, 12);
      expect(material.coveredTargets, {0});
      expect(passage.text, example);
      expect(
        passage.spans
            .where((span) => span.target == 0)
            .map((span) => span.text),
        ['WAITED', 'waiting'],
      );
      expect(StudySenseSnapshot.fromEntry(entry).single.example, isNull);
      expect(sense.withManualMeaning('a different meaning').example, isNull);
    },
  );

  for (final MapEntry(key: language, value: words) in _vocabulary.entries) {
    final translation = language == 'zh' ? 'en' : 'zh';
    final targets = [
      for (final (index, (word, meaning)) in words.indexed)
        _sense(word, meaning, identity: 'local:$index', language: language),
    ];
    for (final genre in ReadingGenre.values) {
      test(
        '$language ${genre.name} varies difficulty and length independently',
        () {
          final trainNotice =
              language == 'en' && genre == ReadingGenre.practical;
          final openingCount = trainNotice ? 3 : 1;
          final outputs = <(ReadingLevel, ReadingLength), ReadingMaterial>{};
          for (final level in ReadingLevel.values) {
            for (final length in ReadingLength.values) {
              final generation = ReadingGeneration(
                targets: targets,
                language: language,
                translationLanguage: translation,
                genre: genre,
                level: level,
                length: length,
                topic: '',
              );
              final material = generateLocalReading(generation)!;
              expect(material.source, ReadingMaterialSource.template);
              expect(material.genre, genre);
              expect(material.translationLanguage, translation);
              expect(material.language, language);
              expect(material.coveredTargets, {
                for (var index = 0; index < words.length; index++) index,
              });
              expect(
                material.targets.map((sense) => sense.key),
                targets.map((sense) => sense.key),
              );
              expect(
                material.paragraphs.every(
                  (paragraph) => paragraph.translation?.isNotEmpty == true,
                ),
                isTrue,
              );
              final (openingClue, advancedClue) =
                  _evidenceClues[language]![genre]!;
              final question = material.questions.first;
              expect(question.evidenceParagraphs, trainNotice ? [1, 2] : [0]);
              expect(question.answer, isNotEmpty);
              expect(
                material.paragraphs[question.evidence].text,
                contains(openingClue),
              );
              final body = material.paragraphs
                  .map((paragraph) => paragraph.text)
                  .join();
              final sentences = RegExp(r'[。！？.!?]').allMatches(body).length;
              expect(
                sentences,
                level == ReadingLevel.advanced
                    ? inInclusiveRange(5, 8)
                    : inInclusiveRange(3, 5),
              );
              if (level == ReadingLevel.advanced) {
                expect(material.questions, hasLength(2));
                expect(
                  material.questions.last.evidence,
                  material.paragraphs.length - 1,
                );
                expect(material.questions.last.prompt, isNot(question.prompt));
                expect(
                  material.paragraphs[material.questions.last.evidence].text,
                  contains(advancedClue),
                );
              }
              expect(
                ReadingMaterial.decode(material.encode()).digest,
                material.digest,
              );
              outputs[(level, length)] = material;
            }
          }
          final brief = outputs[(ReadingLevel.basic, ReadingLength.brief)]!;
          final standard =
              outputs[(ReadingLevel.basic, ReadingLength.standard)]!;
          final advanced =
              outputs[(ReadingLevel.advanced, ReadingLength.brief)]!;
          final full =
              outputs[(ReadingLevel.advanced, ReadingLength.standard)]!;
          expect(brief.paragraphs, hasLength(openingCount));
          expect(standard.paragraphs, hasLength(openingCount + 1));
          expect(advanced.paragraphs, hasLength(openingCount + 1));
          expect(full.paragraphs, hasLength(openingCount + 2));
          expect(
            standard.paragraphs.last.text,
            isNot(advanced.paragraphs.last.text),
          );
          expect(
            full.paragraphs[openingCount].text,
            standard.paragraphs.last.text,
          );
          expect(full.paragraphs.last.text, advanced.paragraphs.last.text);
        },
      );
    }
  }

  test('missing translation keeps the full passage and its evidence', () {
    final result = generateLocalReading(
      _generation('ja-JP', [
        _sense('駅', 'railway station'),
        _sense('切符', 'ticket'),
      ], translation: 'de'),
    )!;
    expect(result.language, 'ja-JP');
    expect(result.source, ReadingMaterialSource.template);
    expect(result.genre, ReadingGenre.practical);
    expect(result.translationLanguage, isNull);
    expect(result.paragraphs.single.translation, isNull);
    expect(result.questions.single.answer, contains('東口'));
    expect(result.coveredTargets, {0, 1});
  });

  test(
    'duplicate surface forms and unrelated meanings use original examples',
    () {
      final words = [
        _sense('platform', 'train platform', example: 'Wait on the platform.'),
        _sense(
          'platform',
          'train platform',
          identity: 'other-book',
          example: 'The platform is busy.',
        ),
      ];
      final duplicate = generateLocalReading(_generation('en', words))!;
      expect(duplicate.source, ReadingMaterialSource.dictionary);
      expect(duplicate.genre, isNull);
      expect(duplicate.translationLanguage, isNull);
      expect(duplicate.paragraphs.map((paragraph) => paragraph.text), [
        'Wait on the platform.',
        'The platform is busy.',
      ]);
      expect(duplicate.coveredTargets, {0, 1});
      expect(
        generateLocalReading(
          _generation('en', [_sense('platform', 'not a train platform')]),
        ),
        isNull,
      );
      final mismatched = generateLocalReading(
        _generation('en', [
          _sense(
            'platform',
            'software platform',
            example: 'We built a software platform.',
          ),
        ]),
      )!;
      expect(mismatched.source, ReadingMaterialSource.dictionary);
      expect(
        mismatched.paragraphs.single.text,
        'We built a software platform.',
      );
      expect(mismatched.questions, isEmpty);
    },
  );

  test('a traditional source or a different theme can use its own example', () {
    final traditional = generateLocalReading(
      _generation('zh-Hant', [
        _sense(
          '站台',
          'train platform',
          language: 'zh-Hant',
          example: '請在三號站台候車。',
        ),
      ]),
    )!;
    expect(traditional.source, ReadingMaterialSource.dictionary);
    expect(traditional.paragraphs.single.text, '請在三號站台候車。');
    final theme = generateLocalReading(
      _generation('en', [
        _sense(
          'platform',
          'train platform',
          example: 'The platform is closed at night.',
        ),
      ], topic: 'A mountain trip'),
    )!;
    expect(theme.source, ReadingMaterialSource.dictionary);
    expect(theme.paragraphs.single.text, 'The platform is closed at night.');
  });

  test(
    'dictionary fallback gets its language from the examples it includes',
    () {
      final tagged = _sense(
        'estación',
        'train station',
        identity: 'es:station',
        language: 'es-MX',
        example: 'La estación está abierta.',
      );
      final untagged = _sense(
        'gare',
        'train station',
        identity: 'fr:station',
        example: 'La gare est ouverte.',
      );
      final withoutExample = _sense('ticket', 'train ticket');
      for (final (requestedLanguage, targets, language, coverage) in [
        ('en', [untagged], 'und', {0}),
        ('es-MX', [withoutExample, tagged], 'es-MX', {1}),
        ('es-MX', [tagged, untagged], 'und', {0, 1}),
      ]) {
        final material = generateLocalReading(
          _generation(requestedLanguage, targets),
        )!;
        expect(material.source, ReadingMaterialSource.dictionary);
        expect(material.language, language);
        expect(material.coveredTargets, coverage);
        expect(material.paragraphs.map((paragraph) => paragraph.text), [
          for (final target in targets) ?target.example,
        ]);
      }
    },
  );
}

StudySenseSnapshot _sense(
  String word,
  String meaning, {
  String identity = 'local',
  String language = 'und',
  String? example,
}) => StudySenseSnapshot(
  wordbookId: 1,
  identity: identity,
  senseIndex: 0,
  word: word,
  meaning: meaning,
  language: language,
  example: example,
);

ReadingGeneration _generation(
  String language,
  List<StudySenseSnapshot> targets, {
  String translation = 'en',
  String topic = '',
}) => ReadingGeneration(
  targets: targets,
  language: language,
  translationLanguage: translation,
  genre: ReadingGenre.practical,
  level: ReadingLevel.basic,
  length: ReadingLength.brief,
  topic: topic,
);

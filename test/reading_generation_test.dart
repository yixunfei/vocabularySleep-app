import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_assistant_models.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_sense_coach.dart';
import 'package:vocabulary_sleep_app/src/services/learning/local_reading_template.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_generation.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_recall_context.dart';
import 'package:vocabulary_sleep_app/src/services/learning/spelling_comparison.dart';

import 'test_support/ai_study_harness.dart';

ReadingGeneration generation(ReadingGenre genre) => ReadingGeneration(
  targets: const [
    StudySenseSnapshot(
      wordbookId: 82,
      identity: 'private-id',
      senseIndex: 1,
      word: 'platform',
      meaning: '站台',
      language: 'en',
      pinned: (
        session: 'private-session',
        snapshot: 'private-version',
        position: 1,
      ),
    ),
    StudySenseSnapshot(
      wordbookId: 13,
      identity: 'another-id',
      senseIndex: 0,
      word: 'delay',
      meaning: '延误',
      language: 'en',
    ),
    StudySenseSnapshot(
      wordbookId: 82,
      identity: 'third-id',
      senseIndex: 0,
      word: 'announce',
      meaning: '宣布',
      language: 'en',
    ),
  ],
  language: 'en',
  translationLanguage: 'zh',
  level: ReadingLevel.basic,
  length: ReadingLength.brief,
  genre: genre,
  topic: '',
);

void main() {
  final output = jsonEncode({
    'version': 1,
    'title': 'Platform notice',
    'paragraphs': [
      {
        'spans': [
          {'text': 'Officials '},
          {'text': 'announced', 'target': 2},
          {'text': ' a '},
          {'text': 'delay', 'target': 1},
          {'text': ' near the station.'},
        ],
      },
    ],
    'questions': [
      {'prompt': 'What happened?', 'answer': 'A delay.', 'evidence': 0},
      {'prompt': 'Where?', 'answer': 'Here.', 'evidence': 99},
    ],
  });
  test(
    'request uses temporary target numbers and passage coverage ignores the title',
    () {
      final task = generation(ReadingGenre.practical);
      final request = task.request();
      final sent = jsonDecode(request.prompt.split('\n').last) as Map;
      expect(sent, task.payload);
      expect(sent['targets'], [
        {'id': 0, 'word': 'platform', 'meaning': '站台'},
        {'id': 1, 'word': 'delay', 'meaning': '延误'},
        {'id': 2, 'word': 'announce', 'meaning': '宣布'},
      ]);
      expect(request.prompt, isNot(contains('private')));
      expect(request.prompt, contains('"additionalEvidence"'));
      expect(request.maxTokens, 1600);
      final material = task.decode(output);
      expect(material.genre, ReadingGenre.practical);
      expect(material.translationLanguage, isNull);
      expect(material.coveredTargets, {1, 2});
      expect(material.questions, hasLength(1));
      expect(material.paragraphs.single.spans[1].text, 'announced');
    },
  );

  test('grounded questions keep all distinct evidence references in order', () {
    final task = generation(ReadingGenre.practical);
    final reply = jsonDecode(output) as Map;
    (reply['paragraphs'] as List).addAll([
      {
        'spans': [
          {'text': 'Please wait on platform four.'},
        ],
      },
      {
        'spans': [
          {'text': 'The next update will be at 9:25.'},
        ],
      },
    ]);
    final question = <String, Object?>{
      'prompt': 'Where do I wait, and when is the next update?',
      'answer': 'Wait on platform four. The update is at 9:25.',
      'evidence': 1,
      'additionalEvidence': [2],
    };
    (reply['questions'] as List)[1] = question;
    final material = task.decode(jsonEncode(reply));
    expect(material.questions.first.evidenceParagraphs, [0]);
    expect(material.questions.last.evidenceParagraphs, [1, 2]);
    expect(material.questions.last.toJson(), question);
    final saved = ReadingMaterial.decode(material.encode());
    expect(saved.questions.last.evidenceParagraphs, [1, 2]);
    expect(saved.digest, material.digest);

    for (final invalid in <Object?>[
      null,
      [],
      2,
      ['2'],
      [2.0],
      [-1],
      [3],
      [1],
      [2, 2],
      [0, 1, 2],
    ]) {
      question['additionalEvidence'] = invalid;
      final decoded = task.decode(jsonEncode(reply));
      expect(decoded.questions.single.evidenceParagraphs, [
        0,
      ], reason: '$invalid');
      expect(decoded.paragraphs.last.text, material.paragraphs.last.text);
    }
  });

  test('coverage ignores target spans cut from longer words', () {
    final source = jsonEncode({
      'version': 1,
      'title': 'Platform and delay',
      'paragraphs': [
        {
          'spans': [
            {'text': 'The platformer used a pre'},
            {'text': 'delay', 'target': 1},
            {'text': ', while another '},
            {'text': 'platform', 'target': 0},
            {'text': 'er '},
            {'text': 'announced', 'target': 2},
            {'text': ' a change in plans.'},
          ],
          'translation': '有人宣布计划有变。',
        },
      ],
      'questions': [
        {'prompt': 'What changed?', 'answer': 'The plans.', 'evidence': 0},
      ],
    });
    final material = generation(ReadingGenre.story).decode(source);
    final paragraph = material.paragraphs.single;
    expect(
      paragraph.text,
      'The platformer used a predelay, while another platformer announced a change in plans.',
    );
    expect(paragraph.translation, '有人宣布计划有变。');
    expect(material.questions.single.evidence, 0);
    expect(material.coveredTargets, {2});
    expect(paragraph.spans.map((span) => span.target), [
      null,
      null,
      null,
      null,
      null,
      2,
      null,
    ]);
    expect(
      paragraph.spans.every((span) => span.unverifiedTarget == null),
      isTrue,
    );
    expect(ReadingMaterial.decode(material.encode()).coveredTargets, {2});
  });

  test('recall selects a verified context that leaves the answer hidden', () {
    final task = generation(ReadingGenre.practical);
    final draft = jsonDecode(output) as Map;
    draft['paragraphs'] = [
      {
        'spans': [
          {'text': 'delay', 'target': 1},
          {'text': '!'},
        ],
      },
      {
        'spans': [
          {'text': 'The train faced a '},
          {'text': 'delay', 'target': 1},
          {'text': ' after more de'},
          {'text': 'lays outside the city.'},
        ],
      },
      {
        'spans': [
          {'text': 'A '},
          {'text': 'delay', 'target': 1},
          {'text': ' was reported as '},
          {'text': 'lateness', 'target': 1},
          {'text': '.'},
        ],
      },
      {
        'spans': [
          {'text': 'Storms caused '},
          {'text': 'delays', 'target': 1},
          {'text': ', and a signal fault '},
          {'text': 'delayed', 'target': 1},
          {'text': ' the last train.'},
        ],
      },
      {
        'spans': [
          {'text': 'Staff '},
          {'text': 'proclaimed', 'target': 2},
          {'text': ' the timetable change.'},
        ],
      },
      {
        'spans': [
          {'text': 'The station an'},
          {'text': 'nounces each change. It '},
          {'text': 'announced', 'target': 2},
          {'text': ' a new timetable at nine.'},
        ],
      },
    ];
    final saved = ReadingMaterial.decode(
      task.decode(jsonEncode(draft)).encode(),
    );
    expect(saved.paragraphs[2].spans[3].unverifiedTarget, 1);
    expect(findReadingRecallParagraph(saved, 1), same(saved.paragraphs[3]));
    expect(findReadingRecallParagraph(saved, 0), isNull);
    expect(findReadingRecallParagraph(saved, 2), isNull);
  });

  test('unspaced matches and irregular forms keep the correct references', () {
    for (final (language, word, form, before, after, verified) in [
      ('ja', 'ICカード', 'ICカード', '駅で', 'を使います。', true),
      ('zh', '站台', '站台', '乘客在', '候车。', true),
      ('en', 'run', 'ran', 'He ', ' to the station.', false),
    ]) {
      final task = ReadingGeneration(
        targets: [
          StudySenseSnapshot(
            wordbookId: 1,
            identity: 'notice',
            senseIndex: 0,
            word: word,
            meaning: 'Station vocabulary',
            language: language,
          ),
        ],
        language: language,
        translationLanguage: 'en',
        genre: ReadingGenre.practical,
        level: ReadingLevel.basic,
        length: ReadingLength.brief,
        topic: '',
      );
      final material = task.decode(
        jsonEncode({
          'version': 1,
          'title': 'Notice',
          'paragraphs': [
            {
              'spans': [
                {'text': before},
                {'text': form, 'target': 0},
                {'text': after},
              ],
            },
          ],
          'questions': [],
        }),
      );
      final paragraph = material.paragraphs.single;
      expect(paragraph.text, '$before$form$after');
      expect(material.coveredTargets, verified ? {0} : isEmpty);
      expect(paragraph.spans[1].unverifiedTarget, verified ? null : 0);
    }
  });

  test('word pattern keeps combining accents and word connectors intact', () {
    expect(studyWordPattern('cafe').hasMatch('cafe\u0301'), isFalse);
    expect(studyWordPattern('駅').hasMatch('駅\u3099'), isFalse);
    expect(studyWordPattern('чай').hasMatch('чайник'), isFalse);
    expect(studyWordPattern('λόγος').hasMatch('λόγος2'), isFalse);
    expect(studyWordPattern('platform').hasMatch('platform_help'), isFalse);
    expect(studyWordPattern('café').hasMatch('«Café»'), isTrue);
    expect(studyWordPattern('ICカード').hasMatch('駅でICカードを使う'), isTrue);
  });

  test(
    'regular English suffixes verify only the selected spelling pattern',
    () {
      for (final (lemma, verified, pending) in [
        ('delay', ['delays', 'delayed', 'delaying'], ['delayes', 'delaied']),
        ('study', ['studies', 'studied', 'studying'], ['studys', 'studyed']),
        (
          'announce',
          ['announces', 'announced', 'announcing'],
          ['announcees', 'announceed', 'announceing'],
        ),
        ('watch', ['watches', 'watched', 'watching'], ['watchs', 'watchies']),
        ('die', ['dies', 'died', 'dying'], ['diing', 'dieing']),
        ('dye', ['dyes', 'dyed', 'dyeing'], ['dying']),
        ('singe', ['singes', 'singed', 'singeing'], ['singing']),
        ('see', ['sees', 'seeing'], ['seed', 'seen', 'seing']),
        ('take', ['takes', 'taking'], ['taked', 'taken']),
        ('go', ['goes', 'going'], ['gos', 'goed']),
        ('stop', ['stops'], ['stopped', 'stopping', 'stoped', 'stoping']),
        ('label', ['labels'], ['labelling', 'labeling']),
      ]) {
        final task = ReadingGeneration(
          targets: [
            StudySenseSnapshot(
              wordbookId: 1,
              identity: lemma,
              senseIndex: 0,
              word: lemma,
              meaning: 'Selected meaning',
              language: 'en-GB',
            ),
          ],
          language: 'en-GB',
          translationLanguage: 'zh',
          genre: ReadingGenre.story,
          level: ReadingLevel.basic,
          length: ReadingLength.brief,
          topic: '',
        );
        final material = task.decode(
          jsonEncode({
            'version': 1,
            'title': 'Forms',
            'paragraphs': [
              {
                'spans': [
                  for (final form in [...verified, ...pending]) ...[
                    {'text': form, 'target': 0},
                    {'text': ' '},
                  ],
                ],
              },
            ],
            'questions': [],
          }),
        );
        final spans = material.paragraphs.single.spans;
        expect(
          [
            for (final span in spans)
              if (span.target == 0) span.text,
          ],
          verified,
          reason: lemma,
        );
        expect(
          [
            for (final span in spans)
              if (span.unverifiedTarget == 0) span.text,
          ],
          pending,
          reason: lemma,
        );
      }
    },
  );

  test('binds supplied translations and genre to the confirmed request', () {
    final input = jsonDecode(output) as Map;
    final paragraphs = input['paragraphs'] as List;
    (paragraphs.single as Map)['translation'] = '站台附近发生了延误。';
    input['genre'] = 'story';
    input['translationLanguage'] = 'de';
    final task = generation(ReadingGenre.practical);
    final material = task.decode(jsonEncode(input));
    expect(material.genre, ReadingGenre.practical);
    expect(material.translationLanguage, 'zh');
    expect(ReadingMaterial.decode(material.encode()).digest, material.digest);

    final invalid = jsonDecode(material.encode()) as Map;
    invalid['genre'] = 'unsupported';
    expect(
      () => ReadingMaterial.decode(jsonEncode(invalid)),
      throwsFormatException,
    );
    invalid['genre'] = 'practical';
    invalid['translationLanguage'] = 123;
    expect(
      () => ReadingMaterial.decode(jsonEncode(invalid)),
      throwsFormatException,
    );
  });

  test(
    'local train story and notice share targets and ask different questions',
    () {
      final story = generateLocalReading(generation(ReadingGenre.story))!;
      final notice = generateLocalReading(generation(ReadingGenre.practical))!;
      expect(story.source, ReadingMaterialSource.template);
      expect(story.coveredTargets, {0, 1, 2});
      expect(notice.coveredTargets, story.coveredTargets);
      final question = notice.questions.single;
      expect(question.evidenceParagraphs, [1, 2]);
      expect(question.answer, contains('platform four'));
      expect(question.answer, contains('9:25'));
      expect(notice.paragraphs[1].text, 'Please wait on platform four.');
      expect(notice.paragraphs[2].text, 'The next update will be at 9:25.');
      expect(story.questions.single.prompt, startsWith('Why'));
    },
  );

  test(
    'malformed responses stay out of cache and regeneration bypasses a valid cache',
    () async {
      var calls = 0;
      final harness = AiStudyHarness(
        clientFactory: () => MockClient((request) async {
          expect(
            (jsonDecode(request.body) as Map)['max_completion_tokens'],
            1600,
          );
          calls++;
          final content = calls == 1 ? 'broken' : output;
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': content},
                },
              ],
            }),
            200,
          );
        }),
      );
      await harness.enable();
      addTearDown(harness.controller.dispose);
      final request = generation(ReadingGenre.story).request();
      await expectLater(
        harness.controller.complete(request),
        throwsA(isA<AiAssistantException>()),
      );
      expect((await harness.controller.complete(request)).fromCache, isFalse);
      expect((await harness.controller.complete(request)).fromCache, isTrue);
      expect(
        (await harness.controller.complete(
          request,
          bypassCache: true,
        )).fromCache,
        isFalse,
      );
      expect(calls, 3);
    },
  );

  test('spelling comparison marks both transposed characters', () {
    final (actual, expected) = spellingDifferences(
      'recieve'.split(''),
      'receive'.split(''),
    );
    expect(actual, {3, 4});
    expect(expected, {3, 4});
  });

  test(
    'sentence feedback uses only the confirmed sentence and accepts it unchanged',
    () {
      final task = AiSenseCoachTask(
        sense: generation(ReadingGenre.story).targets.first,
        language: 'zh',
        sentence: 'I waited on the platform.',
      );
      final prompt = task.request().prompt;
      expect(prompt, isNot(contains('private-session')));
      final payload = jsonDecode(prompt.split('\n').last) as Map;
      expect(payload['sentence'], 'I waited on the platform.');
      expect(payload.containsKey('example'), isFalse);
      final accepted = task.decode(
        '{"version":1,"usable":true,"revision":"","reason":"The station sense is clear."}',
      );
      expect(accepted['usable'], isTrue);
      expect(
        () => task.decode(
          '{"version":1,"usable":true,"revision":"Altered","reason":"Bad contract."}',
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'practical templates have an information task and Japanese text keeps its targets',
    () {
      final selected = generation(ReadingGenre.practical).targets.take(2);
      ReadingMaterial? local(
        ReadingGenre genre,
        Iterable<StudySenseSnapshot> words, {
        String language = 'en',
      }) => generateLocalReading(
        ReadingGeneration(
          targets: words,
          language: language,
          translationLanguage: 'zh',
          genre: genre,
          level: ReadingLevel.basic,
          length: ReadingLength.brief,
          topic: '',
        ),
      );
      final email = local(ReadingGenre.email, selected)!;
      final instructions = local(ReadingGenre.instructions, selected)!;
      expect(email.title, isNot(instructions.title));
      expect(email.questions.single.answer, contains('9:30'));
      expect(instructions.questions.single.answer, contains('departure board'));
      final japanese = local(ReadingGenre.practical, const [
        StudySenseSnapshot(
          wordbookId: 1,
          identity: 'j1',
          senseIndex: 0,
          word: '駅',
          meaning: '车站',
          language: 'ja',
        ),
        StudySenseSnapshot(
          wordbookId: 1,
          identity: 'j2',
          senseIndex: 0,
          word: '切符',
          meaning: '车票',
          language: 'ja',
        ),
      ], language: 'ja')!;
      expect(japanese.coveredTargets, {0, 1});
      expect(japanese.questions.single.answer, contains('券売機'));
    },
  );
}

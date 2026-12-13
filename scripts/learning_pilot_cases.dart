import 'package:vocabulary_sleep_app/src/models/answer_quality.dart';
import 'package:vocabulary_sleep_app/src/models/practice_question_type.dart';

class LearningPilotWord {
  const LearningPilotWord(this.word, this.meanings, {this.example, this.book});

  final String word;
  final List<String> meanings;
  final String? example;
  final String? book;
}

class LearningPilotCase {
  const LearningPilotCase(
    this.words, {
    this.questionType,
    this.facilitatorAnswer,
    this.qualities = const [],
  });

  final List<LearningPilotWord> words;
  final PracticeQuestionType? questionType;
  final String? facilitatorAnswer;
  final List<AnswerQuality> qualities;

  String bookOf(LearningPilotWord word) => word.book ?? words.first.word;
}

const _cabin = LearningPilotWord('cabin', ['小木屋']);
const _porch = LearningPilotWord('porch', ['门廊']);
const _repeatQualities = [
  AnswerQuality.again,
  AnswerQuality.hard,
  AnswerQuality.good,
  AnswerQuality.good,
];
const _homographQualities = [
  AnswerQuality.good,
  AnswerQuality.again,
  AnswerQuality.good,
  AnswerQuality.easy,
];

// Stimuli and facilitator actions from AI_LEARNING_PILOT_PROTOCOL.md.
const learningPilotCases = <int, LearningPilotCase>{
  1: LearningPilotCase([
    LearningPilotWord('bank', ['银行', '河岸'], example: 'We sat on the bank.'),
  ]),
  2: LearningPilotCase([
    LearningPilotWord('spring', [
      '春天',
      '弹簧',
    ], example: 'The spring under the seat is broken.'),
  ]),
  3: LearningPilotCase([
    LearningPilotWord('mute', ['使静音']),
  ]),
  4: LearningPilotCase([
    LearningPilotWord('dim', ['把灯光调暗']),
  ]),
  5: LearningPilotCase(
    [
      LearningPilotWord('draft', ['初稿']),
      LearningPilotWord('draught', ['穿堂风']),
      LearningPilotWord('summary', ['摘要']),
      LearningPilotWord('outline', ['提纲']),
    ],
    questionType: PracticeQuestionType.meaningChoice,
    facilitatorAnswer: '穿堂风',
  ),
  6: LearningPilotCase(
    [
      LearningPilotWord('file', ['文件']),
      LearningPilotWord('rasp', ['锉刀']),
      LearningPilotWord('folder', ['文件夹']),
      LearningPilotWord('bookmark', ['书签']),
    ],
    questionType: PracticeQuestionType.meaningChoice,
    facilitatorAnswer: '锉刀',
  ),
  7: LearningPilotCase(
    [
      LearningPilotWord('receive', ['收到']),
    ],
    questionType: PracticeQuestionType.spelling,
    facilitatorAnswer: 'recieve',
  ),
  8: LearningPilotCase(
    [
      LearningPilotWord('believe', ['相信']),
    ],
    questionType: PracticeQuestionType.spelling,
    facilitatorAnswer: 'beleive',
  ),
  9: LearningPilotCase(
    [
      _cabin,
      _cabin,
      LearningPilotWord('roof', ['屋顶']),
      LearningPilotWord('ladder', ['梯子']),
    ],
    questionType: PracticeQuestionType.flashcard,
    qualities: _repeatQualities,
  ),
  10: LearningPilotCase(
    [
      _porch,
      _porch,
      LearningPilotWord('fence', ['围栏']),
      LearningPilotWord('stair', ['楼梯']),
    ],
    questionType: PracticeQuestionType.flashcard,
    qualities: _repeatQualities,
  ),
  11: LearningPilotCase(
    [
      LearningPilotWord('seal', ['海豹'], book: '动物词书'),
      LearningPilotWord('seal', ['封条'], book: '物品词书'),
      LearningPilotWord('stamp', ['邮票'], book: '物品词书'),
      LearningPilotWord('label', ['标签'], book: '物品词书'),
    ],
    questionType: PracticeQuestionType.flashcard,
    qualities: _homographQualities,
  ),
  12: LearningPilotCase(
    [
      LearningPilotWord('bat', ['蝙蝠'], book: '动物词书'),
      LearningPilotWord('bat', ['球棒'], book: '物品词书'),
      LearningPilotWord('glove', ['手套'], book: '物品词书'),
      LearningPilotWord('net', ['网'], book: '物品词书'),
    ],
    questionType: PracticeQuestionType.flashcard,
    qualities: _homographQualities,
  ),
};

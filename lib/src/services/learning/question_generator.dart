/// 题型生成策略：按词与弱因历史选择练习题型。
///
/// [风险] 本接口只做「选什么题型」的纯决策，不生成题目内容，
/// 不改判题语义。默认实现保留现有四种题型
/// （flashcard/释义选择/拼写/mixed），弱因 → 题型映射规则：
/// - spelling 弱因 → 拼写题优先；
/// - meaning/recall 弱因 → 释义选择优先；
/// - pronunciation 弱因 → flashcard（跟读链路在 UI 层组合）；
/// - 无历史或 mixed 偏好 → 按词序确定性轮换。
library;

import '../../models/practice_question_type.dart';
import '../../models/word_entry.dart';

abstract class QuestionGenerator {
  /// 为一个词选择题型。
  ///
  /// - [weakReasonIds]：该词历史弱因标签（可为空）。
  /// - [position]：该词在本次会话中的序号，用于确定性轮换。
  /// - [preferred]：调用方偏好；`mixed` 表示交给策略决定。
  PracticeQuestionType typeFor(
    WordEntry entry, {
    List<String> weakReasonIds = const <String>[],
    int position = 0,
    PracticeQuestionType preferred = PracticeQuestionType.mixed,
  });
}

class DefaultQuestionGenerator implements QuestionGenerator {
  const DefaultQuestionGenerator();

  static const List<PracticeQuestionType> _rotation = <PracticeQuestionType>[
    PracticeQuestionType.flashcard,
    PracticeQuestionType.meaningChoice,
    PracticeQuestionType.spelling,
  ];

  @override
  PracticeQuestionType typeFor(
    WordEntry entry, {
    List<String> weakReasonIds = const <String>[],
    int position = 0,
    PracticeQuestionType preferred = PracticeQuestionType.mixed,
  }) {
    if (preferred != PracticeQuestionType.mixed) {
      return preferred;
    }
    for (final reason in weakReasonIds) {
      switch (reason) {
        case 'spelling':
          return PracticeQuestionType.spelling;
        case 'meaning':
        case 'recall':
          return PracticeQuestionType.meaningChoice;
        case 'pronunciation':
          return PracticeQuestionType.flashcard;
      }
    }
    final index = position < 0 ? 0 : position % _rotation.length;
    return _rotation[index];
  }
}

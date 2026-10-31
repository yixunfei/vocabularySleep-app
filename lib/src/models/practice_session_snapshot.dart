import 'word_entry.dart';
import 'answer_quality.dart';

/// 一次会话中的题位身份；词 ID 不能区分同词的多次练习。
final class PracticeQuestionIdentity {
  const PracticeQuestionIdentity({
    required this.sessionId,
    required this.index,
  });

  final String sessionId;
  final int index;

  @override
  bool operator ==(Object other) =>
      other is PracticeQuestionIdentity &&
      other.sessionId == sessionId &&
      other.index == index;

  @override
  int get hashCode => Object.hash(sessionId, index);
}

final class PracticeAnswerRecord {
  PracticeAnswerRecord({
    required this.questionIndex,
    required this.wordId,
    required this.remembered,
    List<String> weakReasonIds = const [],
    AnswerQuality? quality,
    this.objectiveCorrect,
  }) : quality = quality ?? AnswerQuality.fromRemembered(remembered),
       weakReasonIds = List.unmodifiable(weakReasonIds) {
    if (this.quality.isRemembered != remembered ||
        (objectiveCorrect == false && this.quality != AnswerQuality.again)) {
      throw ArgumentError('Inconsistent answer snapshot');
    }
  }

  final int questionIndex;
  // 临时词也可作答；有效数据库 ID 过滤由记忆事件写入层负责。
  final int? wordId;
  final bool remembered;
  final AnswerQuality quality;
  final bool? objectiveCorrect;
  final List<String> weakReasonIds;
}

enum PracticeSessionStatus { active, paused, completed }

/// 已确认答案的不可变快照，不包含尚未确认的弹窗或输入状态。
final class PracticeSessionSnapshot {
  PracticeSessionSnapshot({
    required this.sessionId,
    required List<WordEntry> words,
    required this.currentIndex,
    required List<PracticeAnswerRecord> answers,
    required this.status,
  }) : words = List.unmodifiable(words),
       answers = List.unmodifiable(answers),
       rememberedCount = answers.where((answer) => answer.remembered).length {
    _validate();
  }

  final String sessionId;
  final List<WordEntry> words;
  final int currentIndex;
  final List<PracticeAnswerRecord> answers;
  final PracticeSessionStatus status;
  final int rememberedCount;

  int get totalCount => words.length;
  int get answeredCount => answers.length;
  bool get isCompleted => status == PracticeSessionStatus.completed;
  bool get isPaused => status == PracticeSessionStatus.paused;
  WordEntry? get currentWord => isCompleted ? null : words[currentIndex];
  PracticeQuestionIdentity? get currentQuestion => isCompleted
      ? null
      : PracticeQuestionIdentity(sessionId: sessionId, index: currentIndex);

  PracticeSessionSnapshot copyWith({
    int? currentIndex,
    List<PracticeAnswerRecord>? answers,
    PracticeSessionStatus? status,
  }) => PracticeSessionSnapshot(
    sessionId: sessionId,
    words: words,
    currentIndex: currentIndex ?? this.currentIndex,
    answers: answers ?? this.answers,
    status: status ?? this.status,
  );

  void _validate() {
    if (sessionId.trim().isEmpty) {
      throw ArgumentError.value(sessionId, 'sessionId', 'Must not be empty');
    }
    if (currentIndex < 0 || currentIndex > words.length) {
      throw ArgumentError.value(currentIndex, 'currentIndex', 'Out of range');
    }
    if (isCompleted != (currentIndex == words.length)) {
      throw ArgumentError('Session status does not match cursor');
    }
    if (answers.length != currentIndex) {
      throw ArgumentError('Answers must cover every preceding queue position');
    }
    for (var index = 0; index < answers.length; index += 1) {
      final answer = answers[index];
      if (answer.questionIndex != index || answer.wordId != words[index].id) {
        throw ArgumentError('Answer identity does not match queue position');
      }
    }
  }
}

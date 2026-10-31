import '../../models/practice_session_snapshot.dart';
import '../../models/word_entry.dart';
import '../../models/answer_quality.dart';

abstract class PracticeSessionEngine {
  PracticeSessionSnapshot get snapshot;

  /// 提交需携带会话 ID + 题位。同词不同题位分别计次；旧身份提交不推进。
  /// 返回推进后的新快照；会话已完成或暂停时返回当前快照。
  PracticeSessionSnapshot submitAnswer({
    required PracticeQuestionIdentity question,
    required bool remembered,
    List<String> weakReasonIds = const <String>[],
    AnswerQuality? quality,
    bool? objectiveCorrect,
  });

  PracticeSessionSnapshot pause();

  PracticeSessionSnapshot resume();
}

class DefaultPracticeSessionEngine implements PracticeSessionEngine {
  DefaultPracticeSessionEngine._(this._snapshot);

  /// 以词队列创建新会话。
  factory DefaultPracticeSessionEngine.start({
    required String sessionId,
    required List<WordEntry> words,
  }) {
    return DefaultPracticeSessionEngine._(
      PracticeSessionSnapshot(
        sessionId: sessionId,
        words: words,
        currentIndex: 0,
        answers: const <PracticeAnswerRecord>[],
        status: words.isEmpty
            ? PracticeSessionStatus.completed
            : PracticeSessionStatus.active,
      ),
    );
  }

  /// 从快照恢复会话（异常退出/应用重启后继续）。
  factory DefaultPracticeSessionEngine.restore(
    PracticeSessionSnapshot snapshot,
  ) {
    return DefaultPracticeSessionEngine._(snapshot);
  }

  PracticeSessionSnapshot _snapshot;

  @override
  PracticeSessionSnapshot get snapshot => _snapshot;

  @override
  PracticeSessionSnapshot submitAnswer({
    required PracticeQuestionIdentity question,
    required bool remembered,
    List<String> weakReasonIds = const <String>[],
    AnswerQuality? quality,
    bool? objectiveCorrect,
  }) {
    final current = _snapshot;
    if (current.status != PracticeSessionStatus.active ||
        current.currentQuestion != question) {
      return current;
    }
    final wordId = current.currentWord!.id;

    final nextAnswers = <PracticeAnswerRecord>[
      ...current.answers,
      PracticeAnswerRecord(
        questionIndex: question.index,
        wordId: wordId,
        remembered: remembered,
        quality: quality,
        objectiveCorrect: objectiveCorrect,
        weakReasonIds: weakReasonIds,
      ),
    ];
    final nextIndex = current.currentIndex + 1;
    final done = nextIndex >= current.words.length;
    _snapshot = current.copyWith(
      currentIndex: nextIndex,
      answers: nextAnswers,
      status: done ? PracticeSessionStatus.completed : current.status,
    );
    return _snapshot;
  }

  @override
  PracticeSessionSnapshot pause() {
    if (_snapshot.status == PracticeSessionStatus.active) {
      _snapshot = _snapshot.copyWith(status: PracticeSessionStatus.paused);
    }
    return _snapshot;
  }

  @override
  PracticeSessionSnapshot resume() {
    if (_snapshot.status == PracticeSessionStatus.paused) {
      _snapshot = _snapshot.copyWith(status: PracticeSessionStatus.active);
    }
    return _snapshot;
  }
}

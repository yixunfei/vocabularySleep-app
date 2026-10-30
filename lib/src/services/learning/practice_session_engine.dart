/// 练习会话引擎：会话生命周期的纯状态机。
///
/// [风险] 本引擎只建模通用生命周期（题序、已答、暂停/恢复、完成），
/// 不预设 UI 题型细节，也不触发持久化——持久化由调用方在
/// `snapshot` 变化后自行处理。会话 ID 由构造注入，恢复场景直接以
/// 快照重建引擎，保证「退出后能恢复会话、重复提交幂等」。
library;

import '../../models/word_entry.dart';

/// 单题作答记录。
class PracticeAnswerRecord {
  const PracticeAnswerRecord({
    required this.wordId,
    required this.remembered,
    this.weakReasonIds = const <String>[],
  });

  final int wordId;
  final bool remembered;
  final List<String> weakReasonIds;
}

enum PracticeSessionStatus { active, paused, completed }

/// 不可变会话快照：引擎每次推进都返回新快照。
class PracticeSessionSnapshot {
  const PracticeSessionSnapshot({
    required this.sessionId,
    required this.words,
    required this.currentIndex,
    required this.answers,
    required this.status,
  });

  final String sessionId;
  final List<WordEntry> words;
  final int currentIndex;
  final List<PracticeAnswerRecord> answers;
  final PracticeSessionStatus status;

  WordEntry? get currentWord {
    if (status == PracticeSessionStatus.completed) {
      return null;
    }
    if (currentIndex < 0 || currentIndex >= words.length) {
      return null;
    }
    return words[currentIndex];
  }

  int get totalCount => words.length;

  int get answeredCount => answers.length;

  int get rememberedCount =>
      answers.where((record) => record.remembered).length;

  bool get isCompleted => status == PracticeSessionStatus.completed;

  bool get isPaused => status == PracticeSessionStatus.paused;

  PracticeSessionSnapshot copyWith({
    int? currentIndex,
    List<PracticeAnswerRecord>? answers,
    PracticeSessionStatus? status,
  }) {
    return PracticeSessionSnapshot(
      sessionId: sessionId,
      words: words,
      currentIndex: currentIndex ?? this.currentIndex,
      answers: answers ?? this.answers,
      status: status ?? this.status,
    );
  }
}

abstract class PracticeSessionEngine {
  PracticeSessionSnapshot get snapshot;

  /// 提交当前题的答案。幂等：同一题重复提交只生效第一次。
  /// 返回推进后的新快照；会话已完成或暂停时返回当前快照。
  PracticeSessionSnapshot submitAnswer({
    required bool remembered,
    List<String> weakReasonIds = const <String>[],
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
        words: List<WordEntry>.unmodifiable(words),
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
    return DefaultPracticeSessionEngine._(
      PracticeSessionSnapshot(
        sessionId: snapshot.sessionId,
        words: List<WordEntry>.unmodifiable(snapshot.words),
        currentIndex: snapshot.currentIndex,
        answers: List<PracticeAnswerRecord>.unmodifiable(
          snapshot.answers.map(
            (answer) => PracticeAnswerRecord(
              wordId: answer.wordId,
              remembered: answer.remembered,
              weakReasonIds: List<String>.unmodifiable(answer.weakReasonIds),
            ),
          ),
        ),
        status: snapshot.words.isEmpty
            ? PracticeSessionStatus.completed
            : snapshot.status,
      ),
    );
  }

  PracticeSessionSnapshot _snapshot;

  @override
  PracticeSessionSnapshot get snapshot => _snapshot;

  @override
  PracticeSessionSnapshot submitAnswer({
    required bool remembered,
    List<String> weakReasonIds = const <String>[],
  }) {
    final current = _snapshot;
    if (current.status != PracticeSessionStatus.active) {
      return current;
    }
    final word = current.currentWord;
    final wordId = word?.id;
    if (word == null || wordId == null || wordId <= 0) {
      return current;
    }

    // 幂等：同一 wordId 在一次会话中只记录一次答案。
    // [歧义] “重复提交”指同一词的答案事件被重复记录（例如恢复后
    // 重新提交、队列中重复出现的词）。第一次提交后 currentWord 已
    // 推进，因此这里检查全部历史而非仅当前题。
    final alreadyAnswered = current.answers.any(
      (record) => record.wordId == wordId,
    );
    if (alreadyAnswered) {
      // 跳过该词但不记录答案：直接推进游标。
      final nextIndex = current.currentIndex + 1;
      final done = nextIndex >= current.words.length;
      _snapshot = current.copyWith(
        currentIndex: nextIndex,
        status: done ? PracticeSessionStatus.completed : current.status,
      );
      return _snapshot;
    }

    final nextAnswers = <PracticeAnswerRecord>[
      ...current.answers,
      PracticeAnswerRecord(
        wordId: wordId,
        remembered: remembered,
        weakReasonIds: List<String>.unmodifiable(weakReasonIds),
      ),
    ];
    final nextIndex = current.currentIndex + 1;
    final done = nextIndex >= current.words.length;
    _snapshot = current.copyWith(
      currentIndex: nextIndex,
      answers: List<PracticeAnswerRecord>.unmodifiable(nextAnswers),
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

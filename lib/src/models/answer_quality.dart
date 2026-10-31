/// 回答质量四档模型：Again/Hard/Good/Easy。
///
/// [风险] 本模型只定义「用户感知的回答质量」与 SM-2 quality(0-5)、
/// 旧 `remembered`(bool) 之间的映射；实际提交/恢复接线见 PLAN_496。
/// 映射与现有 `remembered ? 4 : 1` 完全对齐：
/// - remembered=true  ↔ quality 4 ↔ Good
/// - remembered=false ↔ quality 1 ↔ Again
/// Hard/Easy 是新增档位，分别映射到 3 和 5；旧记录中不存在这两档，
/// 解释事件时 quality<=2 → Again、quality==3 → Hard、quality==4 → Good、quality>=5 → Easy，
/// 保证历史数据语义不变。
library;

enum AnswerQuality {
  /// 完全想不起来 / 答错：重置进度（SM-2 quality 1）。
  again,

  /// 勉强想起但很吃力：缩短间隔（SM-2 quality 3）。
  hard,

  /// 正常想起：标准推进（SM-2 quality 4）。
  good,

  /// 毫不费力：拉长间隔（SM-2 quality 5）。
  easy;

  /// 映射到 SM-2 的 quality(0-5)。
  int toSm2Quality() {
    return switch (this) {
      AnswerQuality.again => 1,
      AnswerQuality.hard => 3,
      AnswerQuality.good => 4,
      AnswerQuality.easy => 5,
    };
  }

  /// 是否计入「答对」（用于 remembered 计数与 SM-2 正确分支）。
  bool get isRemembered {
    return switch (this) {
      AnswerQuality.again => false,
      AnswerQuality.hard => true,
      AnswerQuality.good => true,
      AnswerQuality.easy => true,
    };
  }

  /// 从旧 bool 记录解释（旧记录只有 remembered 维度）。
  static AnswerQuality fromRemembered(bool remembered) {
    return remembered ? AnswerQuality.good : AnswerQuality.again;
  }

  /// 从旧 SM-2 quality 事件解释（历史 `word_memory_events.quality`）。
  static AnswerQuality fromSm2Quality(int quality) {
    if (quality <= 2) {
      return AnswerQuality.again;
    }
    if (quality == 3) {
      return AnswerQuality.hard;
    }
    if (quality >= 5) {
      return AnswerQuality.easy;
    }
    return AnswerQuality.good;
  }

  String get storageValue => switch (this) {
    AnswerQuality.again => 'again',
    AnswerQuality.hard => 'hard',
    AnswerQuality.good => 'good',
    AnswerQuality.easy => 'easy',
  };

  static AnswerQuality fromStorage(String? raw) {
    return switch ((raw ?? '').trim()) {
      'again' => AnswerQuality.again,
      'hard' => AnswerQuality.hard,
      'easy' => AnswerQuality.easy,
      _ => AnswerQuality.good,
    };
  }
}

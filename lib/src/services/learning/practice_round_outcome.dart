import '../../models/answer_quality.dart';
import '../../models/practice_session_snapshot.dart';
import '../../models/word_entry.dart';

/// Counts attempts separately from entries. Repeated entries use their latest
/// committed answer; identical spellings in different books remain distinct.
class PracticeRoundOutcome {
  PracticeRoundOutcome(PracticeSessionSnapshot snapshot) {
    for (final answer in snapshot.answers) {
      final word = snapshot.words[answer.questionIndex];
      final key = word.stableIdentityKey;
      _words[key] = word;
      _latest[key] = answer;
    }
    attempts = snapshot.answeredCount;
  }

  late final int attempts;
  final Map<String, WordEntry> _words = {};
  final Map<String, PracticeAnswerRecord> _latest = {};
  int get uniqueCount => _words.length;
  List<WordEntry> get all => _words.values.toList(growable: false);
  List<WordEntry> get remembered => [
    for (final key in _words.keys)
      if (_latest[key]!.remembered) _words[key]!,
  ];
  List<WordEntry> get reinforce => [
    for (final key in _words.keys)
      if (_latest[key]!.quality == AnswerQuality.again ||
          _latest[key]!.quality == AnswerQuality.hard)
        _words[key]!,
  ];
  Map<String, int> get reasonCounts {
    final counts = <String, int>{};
    for (final answer in _latest.values.where((a) => !a.remembered)) {
      for (final reason in answer.weakReasonIds.toSet()) {
        counts.update(reason, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return counts;
  }
}

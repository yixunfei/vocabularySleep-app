import '../../models/settings_dto.dart';
import '../../models/word_entry.dart';
import '../../models/word_memory_progress.dart';
import '../../models/practice_session_record.dart';
import '../memory_algorithm.dart';
import '../../models/answer_quality.dart';

/// Pure next-state calculation. Constructing a draft never writes or publishes.
/// Session start/history and task effects remain separate until atomic wiring.
final class PracticeAnswerDraft {
  PracticeAnswerDraft._(
    this.dashboard,
    this.rememberedWords,
    this.progress,
    this.weakReasonIds,
    this.createdAt,
    this.trackedEntriesByWord,
    this.quality,
  );

  final PracticeDashboardState dashboard;
  final Set<String> rememberedWords;
  final WordMemoryProgress? progress;
  final List<String> weakReasonIds;
  final DateTime createdAt;
  final Map<String, WordEntry> trackedEntriesByWord;
  final AnswerQuality quality;

  static PracticeAnswerDraft prepare({
    required PracticeDashboardState before,
    required Set<String> rememberedWords,
    required WordEntry entry,
    required bool remembered,
    required bool addToWrongNotebook,
    required List<String> weakReasonIds,
    required WordMemoryProgress? previousProgress,
    required DateTime now,
    Map<String, WordEntry>? trackedEntriesByWord,
    AnswerQuality? answerQuality,
  }) {
    final quality = answerQuality ?? AnswerQuality.fromRemembered(remembered);
    if (quality.isRemembered != remembered) {
      throw ArgumentError('Quality and recall disagree');
    }
    final key = _normalize(entry.collectionReferenceKey);
    final reasons = weakReasonIds
        .map((item) => item.trim())
        .where(practiceWeakReasonIds.contains)
        .toSet();
    if (reasons.isEmpty) reasons.add('recall');
    final sanitized = List<String>.unmodifiable(reasons);
    final recentRemembered = remembered
        ? _merge(key, before.rememberedWords)
        : before.rememberedWords.where((w) => _normalize(w) != key).toList();
    final recentWeak = !remembered && addToWrongNotebook
        ? _merge(key, before.weakWords)
        : before.weakWords.where((w) => _normalize(w) != key).toList();
    final activeWeak = recentWeak.map(_normalize).toSet();
    final weakReasons = <String, List<String>>{
      for (final item in before.weakReasonIdsByWord.entries)
        if (activeWeak.contains(item.key))
          item.key: List<String>.unmodifiable(item.value),
    };
    if (key.isNotEmpty) {
      if (!remembered && addToWrongNotebook) {
        weakReasons[key] = sanitized;
      } else {
        weakReasons.remove(key);
      }
    }
    final active = {...recentRemembered, ...recentWeak}.map(_normalize).toSet();
    final tracked = trackedEntriesByWord == null
        ? <String, WordEntry>{
            for (final item in before.trackedEntries)
              _normalize(item.toWordEntry().collectionReferenceKey): item
                  .toWordEntry(),
          }
        : Map<String, WordEntry>.of(trackedEntriesByWord);
    if (key.isNotEmpty && (remembered || addToWrongNotebook)) {
      tracked[key] = PracticeTrackedEntrySnapshot.fromWordEntry(
        entry,
      ).toWordEntry();
    }
    tracked.removeWhere((key, _) => !active.contains(key));
    final global = Set<String>.of(rememberedWords);
    if (remembered && key.isNotEmpty) {
      global.add(key);
    } else if (!remembered) {
      global.remove(key);
    }
    final date =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    final sameDay = before.date == date;
    final dashboard = PracticeDashboardState(
      date: date,
      todaySessions: sameDay ? before.todaySessions : 0,
      todayReviewed: (sameDay ? before.todayReviewed : 0) + 1,
      todayRemembered:
          (sameDay ? before.todayRemembered : 0) + (remembered ? 1 : 0),
      totalSessions: before.totalSessions,
      totalReviewed: before.totalReviewed + 1,
      totalRemembered: before.totalRemembered + (remembered ? 1 : 0),
      lastSessionTitle: before.lastSessionTitle,
      rememberedWords: List.unmodifiable(recentRemembered),
      weakWords: List.unmodifiable(recentWeak),
      weakReasonIdsByWord: Map.unmodifiable(weakReasons),
      trackedEntries: List.unmodifiable(
        tracked.values.map(PracticeTrackedEntrySnapshot.fromWordEntry),
      ),
      history: List.unmodifiable(before.history),
      sessionPrefs: before.sessionPrefs,
      roundSettings: before.roundSettings,
      launchCursors: Map.unmodifiable(before.launchCursors),
    );
    return PracticeAnswerDraft._(
      dashboard,
      Set.unmodifiable(global),
      _progress(
        entry.id,
        previousProgress,
        remembered,
        now,
        quality.toSm2Quality(),
      ),
      sanitized,
      now,
      Map.unmodifiable(tracked),
      quality,
    );
  }

  static String _normalize(String value) => value.trim().toLowerCase();

  static List<String> _merge(String key, List<String> existing) => <String>{
    key,
    ...existing.map((w) => w.trim()),
  }.where((w) => w.isNotEmpty).take(40).toList();

  static WordMemoryProgress? _progress(
    int? id,
    WordMemoryProgress? previous,
    bool remembered,
    DateTime now,
    int quality,
  ) {
    if (id == null || id <= 0) return null;
    if (previous != null && previous.wordId != id) {
      throw ArgumentError('Progress identity does not match answer');
    }
    final before = previous ?? WordMemoryProgress(wordId: id);
    final result = MemoryAlgorithm.sm2(
      quality: quality,
      previousEaseFactor: before.easeFactor,
      previousInterval: before.intervalDays,
      consecutiveCorrect: before.consecutiveCorrect,
      now: now,
    );
    return before.copyWith(
      timesPlayed: before.timesPlayed + 1,
      timesCorrect: before.timesCorrect + (remembered ? 1 : 0),
      lastPlayed: now,
      familiarity: result.familiarity,
      easeFactor: result.easeFactor,
      intervalDays: result.intervalDays,
      nextReview: DateTime.parse(result.nextReview),
      consecutiveCorrect: result.consecutiveCorrect,
      memoryState: result.memoryState,
    );
  }
}

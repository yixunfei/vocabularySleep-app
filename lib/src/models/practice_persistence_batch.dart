import 'settings_dto.dart';
import 'word_memory_progress.dart';

/// A single flush of the existing runtime write queue, not a session receipt.
final class PracticePersistenceBatch {
  PracticePersistenceBatch({
    required this.dashboard,
    required Set<String> rememberedWords,
    required List<WordMemoryProgress> progress,
    required List<PracticeMemoryEventWrite> events,
  }) : rememberedWords = Set.unmodifiable(rememberedWords),
       progress = List.unmodifiable(progress),
       events = List.unmodifiable(events);

  final PracticeDashboardState dashboard;
  final Set<String> rememberedWords;
  final List<WordMemoryProgress> progress;
  final List<PracticeMemoryEventWrite> events;
}

final class PracticeMemoryEventWrite {
  PracticeMemoryEventWrite({
    required this.wordId,
    required this.eventKind,
    required this.quality,
    required List<String> weakReasonIds,
    required this.sessionTitle,
    required this.createdAt,
  }) : weakReasonIds = List.unmodifiable(weakReasonIds);
  final int wordId;
  final String eventKind;
  final int quality;
  final List<String> weakReasonIds;
  final String sessionTitle;
  final DateTime createdAt;
}

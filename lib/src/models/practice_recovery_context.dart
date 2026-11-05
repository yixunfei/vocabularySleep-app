import 'dart:convert';

import 'practice_question_type.dart';
import 'practice_session_limits.dart';
import 'settings_dto.dart';
import 'word_entry.dart';

/// Immutable definition: persisted once, independent of the current wordbook.
final class PracticeRecoveryContext {
  PracticeRecoveryContext({
    required this.sessionId,
    required this.title,
    required List<WordEntry> words,
    this.subtitle,
    this.shuffled = false,
    this.rotationKey,
    this.rotationSource,
    this.rotationSourceCount,
    this.rotationBatchSize,
    this.rotationCursorAdvance,
  }) : definition = jsonEncode({
         'format': 2,
         'sessionId': sessionId,
         'title': title.trim(),
         'subtitle': subtitle,
         'shuffled': shuffled,
         'sourceKind': rotationSource == null
             ? 'explicit_queue'
             : 'rotation_scope',
         'rotationKey': rotationKey,
         'rotationSource': rotationSource,
         'rotationSourceCount': rotationSourceCount,
         'rotationBatchSize': rotationBatchSize,
         'rotationCursorAdvance': rotationCursorAdvance,
         'wordbookIds': words.map((w) => w.wordbookId).toSet().toList()..sort(),
         'queue': words
             .map(
               (w) => {
                 'id': w.id,
                 'wordbookId': w.wordbookId,
                 'uid': w.entryUid,
                 'word': w.word,
                 'reference': w.collectionReferenceKey,
                 if (w.id == null || w.id! <= 0)
                   'temporary': PracticeTrackedEntrySnapshot.fromWordEntry(
                     w,
                   ).toJsonMap(),
               },
             )
             .toList(),
       }) {
    validateDefinition(definition);
  }

  PracticeRecoveryContext._restored(Map<String, dynamic> data, this.definition)
    : sessionId = data['sessionId'] as String,
      title = data['title'] as String,
      subtitle = data['subtitle'] as String?,
      shuffled = data['shuffled'] as bool,
      rotationKey = data['rotationKey'] as String?,
      rotationSource = data['rotationSource'] as String?,
      rotationSourceCount = data['rotationSourceCount'] as int?,
      rotationBatchSize = data['rotationBatchSize'] as int?,
      rotationCursorAdvance = data['rotationCursorAdvance'] as int?;

  factory PracticeRecoveryContext.fromDefinition(String raw) =>
      PracticeRecoveryContext._restored(validateDefinition(raw), raw);

  final String sessionId;
  final String title;
  final String? subtitle;
  final bool shuffled;
  final String? rotationKey;
  final String? rotationSource;
  final int? rotationSourceCount, rotationBatchSize, rotationCursorAdvance;
  final String definition;

  static Map<String, dynamic> validateDefinition(String raw) {
    if (utf8.encode(raw).length > maxPracticeRecoveryDefinitionBytes) {
      throw const FormatException('Recovery definition too large');
    }
    final data = (jsonDecode(raw) as Map).cast<String, dynamic>();
    if (data['format'] != 2 ||
        data['sessionId'] is! String ||
        (data['sessionId'] as String).isEmpty ||
        (data['sessionId'] as String).length > 256 ||
        data['title'] is! String ||
        (data['title'] as String).length > 512 ||
        data['shuffled'] is! bool ||
        !['explicit_queue', 'rotation_scope'].contains(data['sourceKind']) ||
        data['wordbookIds'] is! List) {
      throw const FormatException('Invalid recovery definition');
    }
    final queue = data['queue'] as List;
    if (queue.isEmpty || queue.length > maxPracticeSessionWords) {
      throw const FormatException('Invalid recovery queue');
    }
    for (final rawEntry in queue) {
      final entry = rawEntry as Map;
      if ((entry['id'] != null && entry['id'] is! int) ||
          entry['wordbookId'] is! int ||
          entry['word'] is! String ||
          (entry['word'] as String).isEmpty ||
          entry['reference'] is! String ||
          (entry['uid'] != null && entry['uid'] is! String)) {
        throw const FormatException('Invalid recovery word identity');
      }
      if (entry['id'] == null || (entry['id'] as int) <= 0) {
        final temporary = entry['temporary'] as Map;
        if (utf8.encode(jsonEncode(temporary)).length > 16384) {
          throw const FormatException('Temporary recovery word too large');
        }
        final word = WordEntry.fromJsonMap(temporary.cast<String, Object?>());
        if (!matches(entry, word)) {
          throw const FormatException('Temporary recovery identity mismatch');
        }
      }
    }
    final books = queue.map((w) => (w as Map)['wordbookId']).toSet().toList()
      ..sort();
    if (jsonEncode(books) != jsonEncode(data['wordbookIds'])) {
      throw const FormatException('Recovery scope mismatch');
    }
    for (final key in ['subtitle', 'rotationKey', 'rotationSource']) {
      if (data[key] != null &&
          (data[key] is! String || (data[key] as String).length > 2048)) {
        throw const FormatException('Invalid recovery text');
      }
    }
    if (data['rotationSource'] != null &&
        !PracticeRoundSource.values.any(
          (v) => v.name == data['rotationSource'],
        )) {
      throw const FormatException('Invalid rotation source');
    }
    for (final key in [
      'rotationSourceCount',
      'rotationBatchSize',
      'rotationCursorAdvance',
    ]) {
      if (data[key] != null && (data[key] is! int || (data[key] as int) < 0)) {
        throw const FormatException('Invalid rotation context');
      }
    }
    return data;
  }

  static bool matches(Map entry, WordEntry word) =>
      entry['id'] == word.id &&
      entry['wordbookId'] == word.wordbookId &&
      entry['uid'] == word.entryUid &&
      entry['word'] == word.word &&
      entry['reference'] == word.collectionReferenceKey;

  static Map<String, Object?> validateView(Map data) {
    final result = data.cast<String, Object?>();
    for (final key in [
      'autoAddWeakWordsToTask',
      'autoPlayPronunciation',
      'showHintsByDefault',
      'showAnswerFeedbackDialog',
    ]) {
      if (result[key] is! bool) {
        throw const FormatException('Invalid recovery preference');
      }
    }
    if (!PracticeQuestionType.values.any(
      (t) => t.storageValue == result['defaultQuestionType'],
    )) {
      throw const FormatException('Invalid recovery question type');
    }
    if (result.length != 5) {
      throw const FormatException('Unsupported recovery preferences');
    }
    return Map.unmodifiable(result);
  }
}

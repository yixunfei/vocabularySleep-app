import 'dart:convert';

import 'practice_session_snapshot.dart';
import 'word_memory_progress.dart';

/// 尚未发布到 UI 的提交草案。失败时调用方保留同一对象重试。
final class PracticeAnswerCommit {
  PracticeAnswerCommit({
    required this.question,
    required this.wordId,
    required this.remembered,
    required this.createdAt,
    required this.dateKey,
    this.progress,
    this.expectedProgressRevision = 0,
    List<String> weakReasonIds = const [],
  }) : weakReasonIds = List.unmodifiable(weakReasonIds) {
    if (question.sessionId.trim().isEmpty ||
        question.index < 0 ||
        expectedProgressRevision < 0 ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(dateKey)) {
      throw ArgumentError('Invalid answer identity or revision');
    }
    final hasWordId = wordId != null && wordId! > 0;
    if (hasWordId != (progress != null) ||
        (progress != null && progress!.wordId != wordId)) {
      throw ArgumentError('Persistent words require matching progress');
    }
    if (weakReasonIds.length > 32 || utf8.encode(payload).length > 16384) {
      throw ArgumentError('Answer payload exceeds storage budget');
    }
  }

  final PracticeQuestionIdentity question;
  final int? wordId;
  final bool remembered;
  final DateTime createdAt;
  // 由用户本地日期决定，重放时不能按重启后的日期重新计算。
  final String dateKey;
  final WordMemoryProgress? progress;
  final int expectedProgressRevision;
  final List<String> weakReasonIds;

  String get payload => jsonEncode({
    'wordId': wordId,
    'remembered': remembered,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'dateKey': dateKey,
    'progress': progress?.toMap(),
    'expectedProgressRevision': expectedProgressRevision,
    'weakReasonIds': weakReasonIds,
  });
}

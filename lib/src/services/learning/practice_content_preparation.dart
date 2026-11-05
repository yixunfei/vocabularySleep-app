import 'package:flutter/foundation.dart';
import '../../models/word_entry.dart';
import 'practice_content_policy.dart';

typedef PracticeContentPreparation =
    Future<PracticeContentPolicy> Function(List<WordEntry> words);

Future<PracticeContentPolicy> preparePracticeContent(List<WordEntry> words) {
  if (words.length <= 100) return Future.value(PracticeContentPolicy(words));
  return compute(
    _prepareContent,
    words,
    debugLabel: 'practice.content.prepare',
  );
}

PracticeContentPolicy _prepareContent(List<WordEntry> words) =>
    PracticeContentPolicy(words);

import 'dart:convert';
import 'dart:math';

import '../../models/lexicon_practice_content_snapshot_v2.dart';
import '../../models/practice_question_type.dart';
import '../../models/word_entry.dart';
import '../../repositories/practice_meaning_sql_index.dart';
import 'pinned_practice_question.dart';
import 'practice_content_policy.dart';

/// Owners serialize prepare calls and close only after pending work drains.
class PinnedPracticeQuestionBuilder {
  PracticeMeaningSqlIndex? _pool;
  (String, String)? _key;
  bool _closed = false;

  Future<PinnedPracticeQuestion> prepare({
    required LexiconPracticeContentSnapshotV2 snapshot,
    required int position,
    required PracticeQuestionType requested,
    required String presentationRevision,
    required Future<List<WordEntry>> Function(int offset, int limit) readPage,
    Random? random,
  }) async {
    if (_closed) throw StateError('Question builder closed');
    RangeError.checkValueInInterval(
      position,
      0,
      snapshot.length - 1,
      'position',
    );
    final word = (await readPage(position, 1)).single;
    var policy = PracticeContentPolicy(const [], random: random);
    if ((requested == PracticeQuestionType.meaningChoice ||
            requested == PracticeQuestionType.mixed) &&
        normalizePracticeText(word.displayMeaning).isNotEmpty) {
      await _prepareMeanings(snapshot, presentationRevision, readPage);
      policy = PracticeContentPolicy.fromPool(_pool!, random: random);
    }
    if (_closed) throw StateError('Question builder closed');
    final question = PinnedPracticeQuestion(
      snapshotId: snapshot.id,
      position: position,
      word: word,
      requested: requested,
      policy: policy,
    );
    if (question.options.fold<int>(0, (n, s) => n + utf8.encode(s).length) >
        8 * 1024 * 1024) {
      throw const PracticeContentPageLimitException();
    }
    return question;
  }

  Future<void> _prepareMeanings(
    LexiconPracticeContentSnapshotV2 snapshot,
    String revision,
    Future<List<WordEntry>> Function(int offset, int limit) readPage,
  ) async {
    final key = (snapshot.id, revision);
    if (_key == key) return;
    _key = null;
    _pool?.dispose();
    _pool = null;
    final pool = PracticeMeaningSqlIndex();
    try {
      var offset = 0, limit = 60;
      while (offset < snapshot.length) {
        List<WordEntry> page;
        try {
          page = await readPage(offset, limit);
        } on PracticeContentPageLimitException {
          if (limit == 1) rethrow;
          limit = (limit ~/ 2).clamp(1, 60);
          continue;
        }
        if (_closed) throw StateError('Question builder closed');
        if (page.length != min(limit, snapshot.length - offset)) {
          throw StateError('Incomplete practice meaning page');
        }
        pool.append(page.map((word) => word.displayMeaning).toList());
        offset += page.length;
      }
      _pool = pool;
      _key = key;
    } catch (_) {
      pool.dispose();
      rethrow;
    }
  }

  void close() {
    _closed = true;
    _pool?.dispose();
    _pool = null;
    _key = null;
  }
}

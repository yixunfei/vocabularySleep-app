import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../models/practice_content_index.dart';
import '../models/practice_recovered_session.dart';
import '../models/practice_recovery_context.dart';
import '../models/word_entry.dart';
import 'practice_legacy_adoption_archive.dart';

/// The same format-2 checks serve recovery and migration. The migration
/// visitor holds just a batch of resolved words and one original receipt.
final class PracticeLegacyRecoveryReader {
  PracticeLegacyRecoveryReader(this.db, this.readWords);

  final Database db;
  final Map<int, WordEntry> Function(List<int>) readWords;

  PracticeRecoveredSession recover(String id) {
    final words = <WordEntry>[];
    final answers = <PracticeRecoveredAnswer>[];
    final data = _visit(id, words.add, answers.add);
    return PracticeRecoveredSession(
      definition: data.definition,
      view: data.view,
      status: data.status,
      cursor: data.cursor,
      words: words,
      answers: answers,
      contentIndex: PracticeContentIndex(words.map((w) => w.displayMeaning)),
    )..recoveryContext;
  }

  void validate(String id, {void Function(WordEntry)? onWord}) =>
      _visit(id, onWord, null);

  ({String definition, Map view, String status, int cursor}) _visit(
    String id,
    void Function(WordEntry)? onWord,
    void Function(PracticeRecoveredAnswer)? onAnswer,
  ) {
    if (db.autocommit) throw StateError('Legacy recovery requires a snapshot');
    final rows = db.select(
      '''
      SELECT s.*,r.definition_json,r.view_json,r.status,r.format_version
      FROM practice_sessions s LEFT JOIN practice_session_recovery r USING(session_id)
      WHERE session_id=?
    ''',
      [id],
    );
    if (rows.length != 1) throw StateError('Missing recovery session');
    final row = rows.single;
    if (row['format_version'] == 3) {
      throw UnsupportedError(
        'Pinned recovery requires paged content and receipts',
      );
    }
    if (row['format_version'] != 2) {
      throw StateError(
        'Legacy or unsupported recovery format; committed data retained',
      );
    }
    final definition = row['definition_json'] as String;
    final data = PracticeRecoveryContext.validateDefinition(definition);
    final view = PracticeRecoveryContext.validateView(
      jsonDecode(row['view_json'] as String) as Map,
    );
    final cursor = row['cursor'] as int;
    final status = row['status'] as String;
    if (data['format'] != 2 ||
        data['sessionId'] != id ||
        data['title'] != row['title']) {
      throw const FormatException('Recovery definition/ledger mismatch');
    }
    final queue = (data['queue'] as List).cast<Map>();
    if (queue.length != row['total'] ||
        jsonEncode(queue.map((w) => w['id']).toList()) != row['queue_json'] ||
        cursor < 0 ||
        cursor > queue.length ||
        !const {
          'active',
          'paused',
          'completed',
          'abandoned',
        }.contains(status) ||
        (status == 'completed') != (cursor == queue.length)) {
      throw const FormatException('Recovery checkpoint mismatch');
    }
    final archive = PracticeLegacyAdoptionArchive.find(db, id);
    archive?.verifyDefinition(definition);
    final remembered = _verifyRows(
      id,
      queue,
      cursor,
      archive,
      onWord,
      onAnswer,
    );
    if (remembered != row['remembered']) {
      throw const FormatException('Recovery remembered count mismatch');
    }
    return (definition: definition, view: view, status: status, cursor: cursor);
  }

  int _verifyRows(
    String id,
    List<Map> queue,
    int cursor,
    PracticeLegacyAdoptionArchive? archive,
    void Function(WordEntry)? onWord,
    void Function(PracticeRecoveredAnswer)? onAnswer,
  ) {
    final queueScan = db.prepare('''
      SELECT question_index,word_id FROM practice_session_queue
      WHERE session_id=? ORDER BY question_index
    ''');
    final answerScan = db.prepare('''
      SELECT question_index,payload FROM practice_answer_receipts
      WHERE session_id=? ORDER BY question_index
    ''');
    try {
      final positions = queueScan.selectCursor([id]);
      final receipts = answerScan.selectCursor([id]);
      var words = const <int, WordEntry>{};
      var remembered = 0;
      for (var i = 0; i < queue.length; i++) {
        if (i % 100 == 0) {
          final ids = [
            for (final spec in queue.skip(i).take(100))
              if (spec['id'] case final int id when id > 0) id,
          ];
          words = archive == null ? readWords(ids) : archive.words(ids);
        }
        final spec = queue[i], wordId = spec['id'] as int?;
        if (!positions.moveNext() ||
            positions.current['question_index'] != i ||
            positions.current['word_id'] != wordId) {
          throw const FormatException('Recovery queue identity mismatch');
        }
        final word = wordId == null || wordId <= 0
            ? WordEntry.fromJsonMap(
                (spec['temporary'] as Map).cast<String, Object?>(),
              )
            : words[wordId];
        if (word == null || !PracticeRecoveryContext.matches(spec, word)) {
          throw StateError('Recovery word deleted or identity changed');
        }
        if (i < cursor) {
          if (!receipts.moveNext() || receipts.current['question_index'] != i) {
            throw const FormatException('Recovery receipt prefix mismatch');
          }
          final answer = PracticeRecoveredAnswer(
            i,
            receipts.current['payload'] as String,
          );
          final entry = WordEntry.fromJsonMap(
            (answer.data['entry'] as Map).cast<String, Object?>(),
          );
          if (entry.id != word.id ||
              entry.wordbookId != word.wordbookId ||
              entry.word != word.word ||
              entry.entryUid != word.entryUid) {
            throw const FormatException('Recovery receipt mismatch');
          }
          if (answer.remembered) remembered++;
          onAnswer?.call(answer);
        }
        onWord?.call(word);
      }
      if (positions.moveNext() || receipts.moveNext()) {
        throw const FormatException(
          'Unexpected recovery queue or receipt rows',
        );
      }
      return remembered;
    } finally {
      answerScan.dispose();
      queueScan.dispose();
    }
  }
}

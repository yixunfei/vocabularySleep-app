import 'dart:convert';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:sqlite3/sqlite3.dart';

import '../models/settings_dto.dart';
import '../models/word_entry.dart';
import 'rollback_practice_content_store_v2.dart';

/// One unambiguous fixed-content authority, resolved inside the caller snapshot.
class PracticePinnedContentSource {
  PracticePinnedContentSource._(this.db, this.id, this.fresh, this.meta);
  final Database db;
  final String id;
  final bool fresh;
  final Map<String, Object?> meta;

  static bool _has(Database db, String table) => db.select(
    "SELECT 1 FROM sqlite_master WHERE type='table' AND name=?",
    [table],
  ).isNotEmpty;

  factory PracticePinnedContentSource.snapshot(Database db, String id) {
    if (db.autocommit) throw StateError('Pinned source requires a snapshot');
    final candidates = <(bool, Map<String, Object?>)>[];
    for (final pair in [
      (false, 'v2_practice_content_snapshots'),
      (true, 'lexicon_rollback_capture_snapshots'),
    ]) {
      if (!_has(db, pair.$2)) continue;
      for (final row in db.select(
        'SELECT wordbook_id,item_count,scope_kind FROM ${pair.$2} WHERE snapshot_id=?',
        [id],
      )) {
        candidates.add((pair.$1, Map<String, Object?>.from(row)));
      }
    }
    if (candidates.length != 1) {
      throw StateError('Missing or ambiguous pinned content');
    }
    final selected = candidates.single;
    if (selected.$1) RollbackPracticeContentStoreV2(db);
    return PracticePinnedContentSource._(db, id, selected.$1, selected.$2);
  }

  factory PracticePinnedContentSource.session(Database db, String session) {
    final matches = <(bool, String)>[];
    for (final pair in [
      (false, 'v2_practice_session_content'),
      (true, 'lexicon_rollback_capture_sessions'),
    ]) {
      if (!_has(db, pair.$2)) continue;
      for (final row in db.select(
        'SELECT snapshot_id FROM ${pair.$2} WHERE session_id=?',
        [session],
      )) {
        matches.add((pair.$1, row['snapshot_id'] as String));
      }
    }
    if (matches.length != 1) {
      throw StateError('Missing or ambiguous pinned session binding');
    }
    final result = PracticePinnedContentSource.snapshot(db, matches.single.$2);
    if (result.fresh != matches.single.$1) {
      throw StateError('Wrong pinned session storage');
    }
    return result;
  }

  String get snapshots => fresh
      ? 'lexicon_rollback_capture_snapshots'
      : 'v2_practice_content_snapshots';
  String get bindings => fresh
      ? 'lexicon_rollback_capture_sessions'
      : 'v2_practice_session_content';
  String get launches =>
      fresh ? 'lexicon_rollback_capture_launches' : 'v2_practice_launches';
  String get forks =>
      fresh ? 'lexicon_rollback_capture_forks' : 'v2_practice_content_forks';
  bool forkRequestExistsInOtherStore(String requestId) {
    final other = fresh
        ? 'v2_practice_content_forks'
        : 'lexicon_rollback_capture_forks';
    return _has(db, other) &&
        db.select('SELECT 1 FROM $other WHERE request_id=?', [
          requestId,
        ]).isNotEmpty;
  }

  String get itemTable =>
      fresh ? 'lexicon_rollback_capture_items' : 'v2_practice_content_items';
  String get itemsSql => fresh
      ? '(SELECT i.snapshot_id,i.question_index,c.word_id FROM lexicon_rollback_capture_items i JOIN lexicon_rollback_capture_contents c USING(content_sha256))'
      : 'v2_practice_content_items';

  static bool currentWordMatches(Database db, WordEntry entry) => db.select(
    'SELECT 1 FROM words WHERE id=? AND wordbook_id=? AND entry_uid IS ?',
    [entry.id, entry.wordbookId, entry.entryUid],
  ).isNotEmpty;

  void prepareRegistration() {
    if (fresh) RollbackPracticeContentStoreV2(db).prepareSessions();
  }

  void validateFreshAnswer(
    int index,
    WordEntry entry,
    Map input, {
    required bool requireCurrent,
  }) {
    final frozen = RollbackPracticeContentStoreV2(
      db,
    ).positions(id, [index]).single;
    final expected = jsonDecode(frozen.sourcePayloadJson!) as Map;
    final reference = input['contentReference'];
    if (input['contentSnapshotId'] != id ||
        reference is! Map ||
        reference.length != 5 ||
        reference['word_id'] is! int ||
        reference['wordbook_id'] is! int ||
        !mapEquals(reference, expected) ||
        jsonEncode(input['entry']) !=
            jsonEncode(
              PracticeTrackedEntrySnapshot.fromWordEntry(frozen).toJsonMap(),
            ) ||
        entry.id != frozen.id ||
        entry.wordbookId != frozen.wordbookId ||
        entry.entryUid != frozen.entryUid) {
      throw StateError('Answer differs from frozen legacy content');
    }
    if (requireCurrent && !currentWordMatches(db, frozen)) {
      throw StateError('Frozen legacy source identity is no longer current');
    }
  }
}

part of 'database_service_native.dart';

extension AppDatabaseServiceWordbookPage on AppDatabaseService {
  /// Uses the current ID's ordering, never a caller's possibly stale sortIndex.
  /// Null means the known anchor cannot provide this window; use rank fallback.
  List<WordEntry>? getWordsLiteAroundId(
    int wordbookId, {
    required int wordId,
    required int beforeCount,
    required int limit,
  }) {
    RangeError.checkValueInInterval(limit, 1, 100, 'limit');
    RangeError.checkValueInInterval(beforeCount, 0, limit - 1, 'beforeCount');
    final rows = _selectMaps(
      '''
      WITH target AS (
        SELECT sort_index,id FROM words WHERE ${wordbookReadScope(_db, wordbookId)} AND id=?
      ), preceding AS (
        SELECT $_wordEntryLiteSelectColumns FROM words
        WHERE ${wordbookReadScope(_db, wordbookId)} AND (sort_index,id)<(SELECT sort_index,id FROM target)
        ORDER BY sort_index DESC,id DESC LIMIT ?
      ), following AS (
        SELECT $_wordEntryLiteSelectColumns FROM words
        WHERE ${wordbookReadScope(_db, wordbookId)} AND (sort_index,id)>=(SELECT sort_index,id FROM target)
        ORDER BY sort_index,id LIMIT ?
      )
      SELECT $_wordEntryLiteSelectColumns FROM preceding
      UNION ALL
      SELECT $_wordEntryLiteSelectColumns FROM following
      ORDER BY sort_index,id
      ''',
      [
        wordbookId,
        wordId,
        wordbookId,
        beforeCount,
        wordbookId,
        limit - beforeCount,
      ],
    );
    if (rows.length <= beforeCount || rows[beforeCount]['id'] != wordId) {
      return null;
    }
    return rows.map(_wordEntryLiteFromRow).toList(growable: false);
  }

  List<WordEntry> getWordsLiteAtCursor(
    WordbookPageCursor cursor, {
    int limit = 60,
  }) {
    RangeError.checkValueInInterval(limit, 0, 100, 'limit');
    if (limit == 0) return const [];
    final direction = cursor.before ? 'DESC' : 'ASC';
    final comparison = cursor.before ? '<' : '>';
    final rows = _selectMaps(
      'SELECT $_wordEntryLiteSelectColumns FROM words '
      'WHERE ${wordbookReadScope(_db, cursor.wordbookId)} AND (sort_index, id) $comparison (?, ?) '
      'ORDER BY sort_index $direction, id $direction LIMIT ?',
      <Object?>[cursor.wordbookId, cursor.sortIndex, cursor.wordId, limit],
    );
    final entries = rows.map(_wordEntryLiteFromRow);
    return cursor.before
        ? entries.toList(growable: false).reversed.toList(growable: false)
        : entries.toList(growable: false);
  }
}

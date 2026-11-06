import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_search_query.dart';

/// Scalar SQL references only; never hydrates application WordEntry windows.
List<Map<String, Object?>> prefixProfileTargets(
  Database sql,
  WordbookSearchSqlPlan plan,
  int scopeCount, {
  required bool scattered,
}) {
  final offsets = scattered
      ? [for (var i = 0; i < 25; i++) 1500 + 1900 * ((i * 7) % 25)]
      : [0, 49000];
  final targets = <Map<String, Object?>>[];
  for (final offset in offsets) {
    Map<String, Object?>? selected;
    for (var attempt = 0; attempt < (scattered ? 64 : 1); attempt++) {
      final referenceOffset = (offset + attempt).clamp(0, scopeCount - 1);
      final prefix =
          sql.select(
                'SELECT search_word_compact FROM words '
                'WHERE ${plan.whereClause} ORDER BY sort_index,id LIMIT 1 OFFSET ?',
                [...plan.parameters, referenceOffset],
              ).single['search_word_compact']
              as String;
      final row = sql.select(
        'SELECT id,sort_index FROM words WHERE ${plan.whereClause} '
        'AND search_word_compact LIKE ? ORDER BY sort_index,id LIMIT 1',
        [...plan.parameters, '$prefix%'],
      ).single;
      final actualOffset =
          sql.select(
                'SELECT COUNT(*) AS n FROM words '
                'WHERE ${plan.whereClause} AND (sort_index,id)<(?,?)',
                [...plan.parameters, row['sort_index'], row['id']],
              ).single['n']
              as int;
      if (scattered &&
          (prefix.isEmpty || (actualOffset - referenceOffset).abs() > 64)) {
        continue;
      }
      selected = {
        'offset': offset,
        'referenceOffset': referenceOffset,
        'actualOffset': actualOffset,
        'prefix': prefix,
        'id': row['id'],
      };
      break;
    }
    if (selected == null) {
      throw StateError('No independent distant prefix target');
    }
    targets.add(selected);
  }
  if (scattered) {
    final positions = targets.map((t) => t['actualOffset'] as int).toList()
      ..sort();
    if (targets.map((t) => t['id']).toSet().length != 25 ||
        [
          for (var i = 1; i < positions.length; i++)
            positions[i] - positions[i - 1],
        ].any((distance) => distance < 1500)) {
      throw StateError('Scattered targets overlap');
    }
  }
  return targets;
}

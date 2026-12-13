import 'package:sqlite3/sqlite3.dart';

import 'wordbook_search_query.dart';
import 'wordbook_scope_query.dart';

/// Keep the cheap ordered scan when its first bounded segment has a match.
/// Otherwise probe only chooses a plan: the final subquery rechecks all current
/// matches, so the sampled segment never truncates or freezes membership.
(String, List<Object?>) orderedWordbookPrefixPredicate(
  Database database,
  int wordbookId,
  String pattern,
) {
  final matches = database.select(
    'SELECT id FROM (SELECT id, search_word_compact FROM words '
    'WHERE ${wordbookReadScope(database, wordbookId)} ORDER BY sort_index,id LIMIT 64) '
    'WHERE search_word_compact LIKE ? LIMIT 1',
    [wordbookId, pattern],
  );
  if (matches.isNotEmpty) {
    return ('search_word_compact LIKE ?', [pattern]);
  }
  return (
    'id IN (SELECT id FROM words WHERE ${wordbookReadScope(database, wordbookId)} '
        'AND search_word_compact LIKE ?)',
    [wordbookId, pattern],
  );
}

/// Avoid reading large word rows to reject sparse word-only matches. A bounded
/// covering-index probe keeps dense, small result windows on the ordered scan.
/// The probe only chooses a query plan: the final SELECT rechecks the predicate,
/// so a concurrent import/delete cannot make a stale ID list authoritative.
String orderedWordbookSearchWhere(
  Database database,
  WordbookSearchSqlPlan plan, {
  required int limit,
  int offset = 0,
}) {
  if (!plan.wordOnly || limit == 0) return plan.whereClause;
  final window = limit < 0 ? 4096 : limit + (offset < 0 ? 0 : offset);
  final probeLimit = window.clamp(1, 4096);
  final matches = database.select(
    'SELECT id FROM words WHERE ${plan.whereClause} LIMIT ?',
    [...plan.parameters, probeLimit],
  );
  if (matches.length == probeLimit) return plan.whereClause;
  return 'id IN (SELECT id FROM words WHERE ${plan.whereClause})';
}

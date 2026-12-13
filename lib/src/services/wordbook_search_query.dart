import '../utils/search_text_normalizer.dart' as search_text;

const referencedWordbookScope =
    'id IN (SELECT word_id FROM v2_wordbook_scope WHERE wordbook_id = ?)';

class WordbookSearchSqlPlan {
  const WordbookSearchSqlPlan({
    required this.whereClause,
    required this.parameters,
    this.wordOnly = false,
  });

  final String whereClause;
  final List<Object?> parameters;
  final bool wordOnly;
}

WordbookSearchSqlPlan buildWordbookSearchSqlPlan({
  required int wordbookId,
  required String query,
  required String mode,
  bool referencedCollection = false,
  String? readScope,
}) {
  final scope =
      readScope ??
      (referencedCollection ? referencedWordbookScope : 'wordbook_id = ?');
  final normalizedQuery = search_text.normalizeSearchText(query);
  if (normalizedQuery.isEmpty) {
    return WordbookSearchSqlPlan(
      whereClause: scope,
      parameters: <Object?>[wordbookId],
    );
  }

  final likeQuery = _buildContainsLikePattern(normalizedQuery);
  final fuzzyLikeQuery = search_text.buildFuzzySqlLikePattern(query);
  final resolvedFuzzyPattern = fuzzyLikeQuery.isEmpty
      ? likeQuery
      : fuzzyLikeQuery;
  return switch (mode.trim()) {
    'word' => WordbookSearchSqlPlan(
      wordOnly: true,
      whereClause: '$scope AND search_word LIKE ?',
      parameters: <Object?>[wordbookId, likeQuery],
    ),
    'meaning' => WordbookSearchSqlPlan(
      whereClause:
          '$scope AND (COALESCE(search_meaning, \'\') LIKE ? OR COALESCE(search_details, \'\') LIKE ?)',
      parameters: <Object?>[wordbookId, likeQuery, likeQuery],
    ),
    'fuzzy' => WordbookSearchSqlPlan(
      whereClause:
          '$scope AND (search_word_compact LIKE ? OR COALESCE(search_details_compact, \'\') LIKE ?)',
      parameters: <Object?>[
        wordbookId,
        resolvedFuzzyPattern,
        resolvedFuzzyPattern,
      ],
    ),
    _ => WordbookSearchSqlPlan(
      whereClause:
          '$scope AND (search_word LIKE ? OR COALESCE(search_meaning, \'\') LIKE ? OR COALESCE(search_details, \'\') LIKE ?)',
      parameters: <Object?>[wordbookId, likeQuery, likeQuery, likeQuery],
    ),
  };
}

String _buildContainsLikePattern(String raw) {
  final escaped = raw
      .replaceAll('\\', '\\\\')
      .replaceAll('%', '\\%')
      .replaceAll('_', '\\_');
  return '%$escaped%';
}

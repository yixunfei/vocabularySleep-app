import 'word_entry.dart';
import 'word_field.dart';
import 'word_collection_reference.dart';

/// Builds the summary-only representation used while browsing large books.
/// Keeping this decoder outside the database connection lets both the normal
/// and background query paths produce identical `WordEntry` instances.
WordEntry wordEntryFromLiteRow(Map<String, Object?> row) {
  String? nullableText(Object? raw) {
    final text = sanitizeDisplayText('${raw ?? ''}');
    return text.isEmpty ? null : text;
  }

  final primaryGloss = nullableText(row['primary_gloss']);
  final resolvedMeaning = primaryGloss ?? nullableText(row['meaning']);
  // Lite rows have no field JSON or child-table data. The summary is already
  // fully represented by the selected gloss/meaning columns, so avoid routing
  // each row through the full fields getter and a second copyWith allocation.
  return WordEntry(
    id: (row['id'] as num?)?.toInt(),
    wordbookId: ((row['wordbook_id'] as num?) ?? 0).toInt(),
    word: sanitizeDisplayText('${row['word'] ?? ''}'),
    meaning: resolvedMeaning,
    entryUid: nullableText(row['entry_uid']),
    primaryGloss: primaryGloss,
    schemaVersion: nullableText(row['schema_version']),
    sortIndex: (row['sort_index'] as num?)?.toInt(),
    rawContent: resolvedMeaning ?? '',
  );
}

/// Same normalization stages as the lite decoder followed by its identity getter.
String collectionReferenceFromLiteRow(Map<String, Object?> row) {
  final uid = entryUidCollectionReference(
    sanitizeDisplayText('${row['entry_uid'] ?? ''}'),
  );
  if (uid != null) return uid;
  final primary = sanitizeDisplayText('${row['primary_gloss'] ?? ''}');
  final meaning = primary.isNotEmpty
      ? primary
      : sanitizeDisplayText('${row['meaning'] ?? ''}');
  return wordCollectionReference(
    word: sanitizeDisplayText('${row['word'] ?? ''}'),
    gloss: primary.isNotEmpty ? primary : sanitizeDisplayText(meaning),
    rawContent: meaning,
  );
}

bool mayMatchCollectionReferenceFromLiteRow(
  Map<String, Object?> row,
  CollectionReferenceMatcher matcher,
) {
  if (matcher.trackedHistory &&
      matcher.matchesLegacyWord(sanitizeDisplayText('${row['word'] ?? ''}'))) {
    return true;
  }
  final uid = entryUidCollectionReference(
    sanitizeDisplayText('${row['entry_uid'] ?? ''}'),
  );
  return uid != null
      ? matcher.contains(uid)
      : matcher.mayMatchDecodedWord(
          sanitizeDisplayText('${row['word'] ?? ''}'),
        );
}

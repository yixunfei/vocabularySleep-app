part of 'lexicon_application_backup_v2.dart';

const _backupPackageJoin = '''
  LEFT JOIN payload.book_items k ON k.item_id=s.book_item_id
    AND k.book_id=s.book_id AND k.entry_id=s.entry_id
  LEFT JOIN payload.entries e ON e.entry_id=k.entry_id AND e.revision=r.revision
''';

void _verifyBackupWordOwnership(Database application) {
  // The package foreign key alone does not establish which book owns a word.
  final mismatch = application.select('''
    SELECT 1 FROM v2_app_word_refs r
    JOIN v2_study_items s ON s.local_id=r.word_id AND s.study_id=r.study_id
    JOIN v2_content_packages p ON p.package_id=r.package_id
    WHERE p.book_id<>s.book_id LIMIT 1
  ''');
  if (mismatch.isNotEmpty) {
    throw StateError('Backup application content reference mismatch');
  }
}

/// Cross-file FKs cannot be expressed by the application SQLite schema. Join
/// the read-only files so only mismatches need to cross the SQLite boundary.
void _verifyBackupReferences(
  String databasePath,
  String packageDirectory,
  Map<String, String> package,
) {
  final application = sqlite3.open(
    databasePath,
    mode: OpenMode.readOnly,
    uri: true,
  );
  try {
    application.execute('PRAGMA trusted_schema=OFF');
    application.execute('PRAGMA query_only=ON');
    final content = Uri.file(
      p.join(packageDirectory, 'content.sqlite'),
    ).replace(queryParameters: {'mode': 'ro'});
    application.execute('ATTACH DATABASE ? AS payload', [content.toString()]);
    application.execute('BEGIN');
    final packageId = package['package_id']!;
    final bookId = package['book_id']!;
    // The caller already checked package ownership across the whole catalog.
    // Start from the indexed study items for this book.
    // Adopted words retain the app's ordering. For newly bound words the
    // catalog position must be the same as the package position.
    final invalidWord = application.select(
      '''
      SELECT 1 FROM main.v2_study_items s
      JOIN main.v2_app_word_refs r ON r.word_id=s.local_id AND r.study_id=s.study_id
      JOIN main.words w ON w.id=r.word_id
      $_backupPackageJoin
      WHERE s.book_id=? AND r.package_id=? AND (
        e.entry_id IS NULL OR
        (s.legacy_word_id IS NULL AND w.sort_index IS NOT NULL
         AND k.ordinal IS NOT w.sort_index)
      ) LIMIT 1
    ''',
      [bookId, packageId],
    );
    if (invalidWord.isNotEmpty) {
      throw StateError('Backup application content reference mismatch');
    }
    _verifyBackupQuestionOrdinals(application, packageId, bookId);
  } finally {
    application.dispose();
  }
}

void _verifyBackupQuestionOrdinals(
  Database application,
  String packageId,
  String bookId,
) {
  final statement = application.prepare('''
    SELECT s.study_id,s.legacy_word_id,r.ordinal,
      s.book_id=?2 AND e.entry_id IS NOT NULL AS identity_matches
    FROM main.v2_practice_content_items r
    JOIN main.v2_study_items s ON s.study_id=r.study_id
    $_backupPackageJoin
    WHERE r.package_id=?1 AND (
      s.book_id<>?2 OR e.entry_id IS NULL OR
      (r.ordinal IS NOT NULL AND k.ordinal IS NOT r.ordinal)
    )
  ''');
  try {
    final mismatches = statement.selectCursor([packageId, bookId]);
    while (mismatches.moveNext()) {
      final row = mismatches.current;
      final legacyId = row['legacy_word_id'] as int?;
      final ordinal = row['ordinal'] as int?;
      if (row['identity_matches'] != 1 ||
          legacyId == null ||
          ordinal == null ||
          !matchesInitialAdoptedOrdinalV2(
            application,
            studyId: row['study_id'] as String,
            legacyWordId: legacyId,
            packageId: packageId,
            ordinal: ordinal,
          )) {
        throw StateError('Backup application content reference mismatch');
      }
    }
  } finally {
    statement.dispose();
  }
}

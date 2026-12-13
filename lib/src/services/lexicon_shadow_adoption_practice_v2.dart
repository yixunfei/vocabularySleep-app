part of 'lexicon_shadow_preparation_v2.dart';

Map<String, Object?> _freezeAdoptionPractice(
  Database target,
  Database input,
  String sourcePath,
  List<String> sessions,
) {
  final service = AppDatabaseService.forPracticeWriter(input, sourcePath);
  final reader = PracticeLegacyRecoveryReader(input, service.getFullWordsByIds);
  target.execute('BEGIN IMMEDIATE');
  try {
    createLegacyAdoptionPracticeArchive(target);
    final insert = target.prepare('''
      INSERT INTO legacy_adoption_practice_words VALUES(?,?,?,?)
      ON CONFLICT(session_id,word_id) DO NOTHING
    ''');
    try {
      for (final id in sessions) {
        final row = input.select(
          'SELECT definition_json FROM practice_session_recovery WHERE session_id=?',
          [id],
        ).single;
        addLegacyAdoptionPracticeSession(
          target,
          id,
          row['definition_json'] as String,
        );
        reader.validate(
          id,
          onWord: (word) => archiveLegacyAdoptionPracticeWord(insert, id, word),
        );
      }
    } finally {
      insert.dispose();
    }
    sealLegacyAdoptionPracticeArchive(target);
    final report = auditLexiconShadowTablesV2(
      target,
      adoptedLegacyPracticeTables,
    );
    target.execute('COMMIT');
    return report;
  } catch (_) {
    if (!target.autocommit) target.execute('ROLLBACK');
    rethrow;
  }
}

void _verifyAdoptionPractice(Database db, Map manifest, List<String> sessions) {
  final archive = manifest['legacy_practice'];
  final present = db.select('''
    SELECT name FROM sqlite_master WHERE type='table'
    AND name IN ('legacy_adoption_practice_sessions','legacy_adoption_practice_words')
  ''');
  if (sessions.isEmpty) {
    if (archive != null || present.isNotEmpty) {
      throw StateError('Unexpected legacy practice archive');
    }
    return;
  }
  if (archive is! Map ||
      present.length != adoptedLegacyPracticeTables.length ||
      jsonEncode(
            db
                .select(
                  'SELECT session_id FROM legacy_adoption_practice_sessions ORDER BY session_id',
                )
                .map((r) => r['session_id'])
                .toList(),
          ) !=
          jsonEncode(sessions) ||
      jsonEncode(auditLexiconShadowTablesV2(db, adoptedLegacyPracticeTables)) !=
          jsonEncode(archive)) {
    throw StateError('Legacy practice archive differs from the reviewed copy');
  }
}

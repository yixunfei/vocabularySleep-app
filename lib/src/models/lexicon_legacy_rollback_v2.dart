import 'package:path/path.dart' as p;

/// A reviewable isolated candidate, never permission to switch the application.
class LexiconLegacyRollbackV2 {
  const LexiconLegacyRollbackV2(this.directory, this.convertedWords);
  final String directory;
  final int convertedWords;
  String get databasePath => p.join(directory, 'application.sqlite');
}

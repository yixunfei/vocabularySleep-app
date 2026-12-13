import 'package:path/path.dart' as p;

/// A self-contained application SQLite snapshot plus all registered packages.
/// Secure storage, playConfig API keys, external media/cache and uncommitted
/// memory are not included.
class LexiconApplicationBackupV2 {
  const LexiconApplicationBackupV2({
    required this.directory,
    required this.packageCount,
    required this.databaseSha256,
  });
  final String directory;
  final int packageCount;
  final String databaseSha256;
  String get databasePath => p.join(directory, 'application.sqlite');
  String get contentRoot => p.join(directory, 'content');
}

/// A newly published isolated application; never replaces the running DB.
class LexiconRestoredApplicationV2 {
  const LexiconRestoredApplicationV2(this.directory);
  final String directory;
  String get databasePath => p.join(directory, 'application.sqlite');
  String get contentRoot => p.join(directory, 'content');
}

import 'package:sqlite3/sqlite3.dart';

const applicationSchemaVersion = 10;
const historicalApplicationSchemaVersions = {7, 9};

void assertIsolatedApplicationConnection(Database db) {
  if (readIsolatedApplicationSchemaVersion(db) != applicationSchemaVersion) {
    throw StateError('Unsupported isolated application version');
  }
}

int readIsolatedApplicationSchemaVersion(Database db) {
  if (db
      .select(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name='lexicon_isolation_meta'",
      )
      .isEmpty) {
    throw StateError('Database is not an isolated application');
  }
  final rows = db.select('SELECT * FROM lexicon_isolation_meta');
  if (rows.length != 1 ||
      rows.single['singleton'] != 1 ||
      rows.single['version'] != 1) {
    throw StateError('Unsupported isolated application version');
  }
  return db.select('PRAGMA user_version').single.values.single as int;
}

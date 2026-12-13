part of 'database_service_native.dart';

class _IsolatedBuiltInSource extends AssetBuiltInWordbookSource {
  const _IsolatedBuiltInSource();
  @override
  Future<List<BuiltInWordbookConfig>> listBuiltInWordbooks() async => const [];
}

AppDatabaseService _isolatedService(String path) =>
    AppDatabaseService(
        WordbookImportService(),
        builtInWordbookSource: const _IsolatedBuiltInSource(),
      )
      ..dbPath = path
      .._databasePathResolved = true
      .._isolationDirectory = File(path).parent;

Future<AppDatabaseService> _createIsolatedApplicationDatabase(
  String path,
) async {
  final requested = File(path).absolute;
  await requested.parent.create(recursive: true);
  final directory = await requested.parent.resolveSymbolicLinks();
  final file = File(p.join(directory, p.basename(requested.path)));
  // Exclusive creation refuses any existing source, user DB or earlier attempt.
  await file.create(exclusive: true);
  final service = _isolatedService(file.path);
  try {
    service._openDatabase();
    service._runInTransaction(() {
      service._createTables();
      service._applySchemaMigrations();
      service.ensureSpecialWordbooks();
      service._db.execute(
        '''CREATE TABLE lexicon_isolation_meta(
        singleton INTEGER PRIMARY KEY CHECK(singleton=1),version INTEGER NOT NULL)''',
      );
      service._db.execute('INSERT INTO lexicon_isolation_meta VALUES (1,1)');
    });
    service._initialized = true;
    return service;
  } catch (_) {
    try {
      service._db.dispose();
    } catch (_) {}
    rethrow; // Preserve failed new files for diagnosis; do not replace sources.
  }
}

Future<AppDatabaseService> _openIsolatedApplicationDatabase(String path) async {
  final file = File(path).absolute;
  final type = await FileSystemEntity.type(file.path, followLinks: false);
  if (type != FileSystemEntityType.file &&
      (type != FileSystemEntityType.notFound ||
          await FileSystemEntity.type(
                '${file.path}.restore_pending',
                followLinks: false,
              ) !=
              FileSystemEntityType.file)) {
    throw StateError('Missing regular isolated application database');
  }
  final resolved = p.join(
    await file.parent.resolveSymbolicLinks(),
    p.basename(file.path),
  );
  final service = _isolatedService(resolved);
  try {
    service._openStartupDatabase(
      beforeOpen: () {
        final probe = sqlite3.open(resolved, mode: OpenMode.readOnly);
        try {
          assertIsolatedApplicationConnection(probe);
          assertCompletedLexiconAdoption(probe);
        } finally {
          probe.dispose();
        }
      },
    );
    service._applySchemaMigrations();
    service._initialized = true;
    return service;
  } catch (_) {
    try {
      service._db.dispose();
    } catch (_) {}
    rethrow;
  }
}

/// Raw migration connections can resume work, but application readers must not
/// interpret partially replaced legacy fields as a runnable application.
void assertCompletedLexiconAdoption(Database db) {
  if (db
      .select(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name='lexicon_rollback_meta'",
      )
      .isNotEmpty) {
    final marker = db.select(
      'SELECT version,phase,destination FROM lexicon_rollback_meta',
    );
    final path = db
        .select('PRAGMA database_list')
        .singleWhere((r) => r['name'] == 'main')['file'];
    if (marker.length != 1 ||
        marker.single['version'] != 4 ||
        marker.single['phase'] != 'ready' ||
        marker.single['destination'] is! String ||
        path is! String ||
        !p.equals(marker.single['destination'] as String, path)) {
      throw StateError('Legacy rollback is incomplete or unpublished');
    }
  }
  if (db
      .select(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name='v2_shadow_adoption_meta'",
      )
      .isEmpty) {
    return;
  }
  final rows = db.select('SELECT phase FROM v2_shadow_adoption_meta');
  if (rows.length != 1 ||
      rows.single['phase'] != 'references_ready' ||
      db
          .select(
            "SELECT 1 FROM v2_shadow_adoption_books WHERE status NOT IN ('adopted','retained') LIMIT 1",
          )
          .isNotEmpty) {
    throw StateError(
      'Reference adoption is incomplete; resume the migration job first',
    );
  }
}

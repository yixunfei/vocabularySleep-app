import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';

import 'package:vocabulary_sleep_app/src/services/lexicon_runtime_selection_v2.dart';

/// Only for explicitly launched native test targets, never default bootstrap.
class LexiconRuntimeSession {
  LexiconRuntimeSession._(this.database, this.catalog, this.runtimeSelection);
  final LexiconRuntimeSelectionV2 runtimeSelection;
  final AppDatabaseService database;
  final LexiconApplicationCatalogV2 catalog;

  static Future<LexiconRuntimeSession> open(
    String root, {
    String? packagePath,
    bool compactReferences = false,
  }) async {
    if (!p.isAbsolute(root)) {
      throw ArgumentError('Absolute sandbox required');
    }
    final resolved = await Directory(root).resolveSymbolicLinks();
    if (!await File(p.join(resolved, '.practice-process-test')).exists()) {
      throw StateError('Marked test root required');
    }
    // Check all paths used by the platform adapter before any database writes.
    for (final name in [
      'support',
      'documents',
      'cache',
      'temp',
      'downloads',
      'content',
    ]) {
      final directory = Directory(p.join(resolved, name));
      await directory.create(recursive: true);
      if (!p.isWithin(resolved, await directory.resolveSymbolicLinks())) {
        throw StateError('Sandbox directory escapes test root: $name');
      }
    }
    final path = p.join(resolved, 'support', 'vocabulary.db');
    final contentRoot = p.join(resolved, 'content');
    final hasSelection =
        await FileSystemEntity.type(
          p.join(resolved, 'lexicon-runtime.sqlite'),
          followLinks: false,
        ) !=
        FileSystemEntityType.notFound;
    if (hasSelection) {
      if (packagePath != null) {
        throw StateError('Cannot reseed selected runtime');
      }
      final selection = await LexiconRuntimeSelectionV2.open(
        resolved,
        initialDatabasePath: path,
        initialContentRoot: contentRoot,
      );
      final location = await selection.openLocation();
      final database = await AppDatabaseService.openIsolated(
        location.databasePath,
      );
      try {
        final catalog = await LexiconApplicationCatalogV2.open(
          database,
          location.contentRoot,
        );
        return LexiconRuntimeSession._(database, catalog, selection);
      } catch (_) {
        database.dispose();
        rethrow;
      }
    }
    final exists =
        await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.notFound;
    if (exists && packagePath != null) {
      throw StateError('Seed package is only accepted for a new test database');
    }
    final database = exists
        ? await AppDatabaseService.openIsolated(path)
        : await AppDatabaseService.createIsolated(path);
    LexiconApplicationCatalogV2? catalog;
    try {
      catalog = await LexiconApplicationCatalogV2.open(
        database,
        p.join(resolved, 'content'),
        compactReferences: compactReferences,
      );
      if (packagePath != null) {
        await catalog.installNewBook(
          packagePath,
          name: 'Lexicon runtime fixture',
          glossLanguage: 'zh',
        );
      }
      final selection = await LexiconRuntimeSelectionV2.open(
        resolved,
        initialDatabasePath: path,
        initialContentRoot: contentRoot,
      );
      return LexiconRuntimeSession._(database, catalog, selection);
    } catch (_) {
      await catalog?.close();
      database.dispose();
      rethrow;
    }
  }

  Future<void> close() async {
    await catalog.close();
    database.dispose();
  }
}

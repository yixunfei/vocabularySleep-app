import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import '../models/lexicon_entry_v2.dart';
import '../models/lexicon_collection_import_v2.dart';
import '../models/lexicon_overlay_v2.dart';
import '../models/lexicon_package_manifest_v2.dart';
import '../models/lexicon_revision_v2.dart';
import '../models/lexicon_wordbook_export_v2.dart';
import '../repositories/lexicon_content_repository_v2.dart';
import '../repositories/lexicon_user_store_v2.dart';
import 'database_service_native.dart';
import 'lexicon_package_installer_v2.dart';
import 'lexicon_reference_layout_v2.dart';
import 'wordbook_scope_query.dart';

part 'lexicon_wordbook_export_records_v2.dart';
part 'lexicon_collection_export_v2.dart';
part 'lexicon_collection_import_v2.dart';
part 'lexicon_collection_import_records_v2.dart';

Future<LexiconWordbookExportV2> runLexiconWordbookExportV2(
  String databasePath,
  String contentRoot,
  int wordbookId,
  String outputRoot,
) => Isolate.run(
  () => exportLexiconWordbookV2(
    databasePath: databasePath,
    contentRoot: contentRoot,
    wordbookId: wordbookId,
    outputRoot: outputRoot,
  ),
);

/// Run in an isolate. Only the explicitly marked application DB is read.
/// Progress is awaited to support backpressure; it never receives user content.
Future<LexiconWordbookExportV2> exportLexiconWordbookV2({
  required String databasePath,
  required String contentRoot,
  required int wordbookId,
  required String outputRoot,
  Future<void> Function(int completed)? onProgress,
}) async {
  await LexiconPackageManifestV2.requireFile(databasePath);
  final root = await Directory(outputRoot).resolveSymbolicLinks();
  final db = sqlite3.open(databasePath, mode: OpenMode.readOnly);
  Directory? staging;
  var databaseClosed = false;
  try {
    assertIsolatedApplicationConnection(db);
    db.execute('PRAGMA temp_store=FILE');
    db.execute('BEGIN');
    final book = _readExportBook(db, wordbookId);
    final registeredRoot =
        db.select('SELECT root FROM v2_content_meta').single['root'] as String;
    final resolvedRoot = await Directory(contentRoot).resolveSymbolicLinks();
    if (!p.equals(registeredRoot, resolvedRoot)) {
      throw StateError('Export content root mismatch');
    }
    final collection = book['kind'] == 'reference_collection';
    if (collection) _prepareCollectionMembers(db, book);
    await onProgress?.call(0);
    staging = await Directory(root).createTemp('.lexicon-export-');
    final payload = File(p.join(staging.path, 'items.jsonl'));
    final (written, sources) = await _writeExportContent(
      db,
      resolvedRoot,
      book,
      staging,
      payload,
      onProgress,
    );
    final (completed, bytes, digest) = written;
    await File(p.join(staging.path, 'manifest.json')).writeAsString(
      jsonEncode({
        'format': collection
            ? 'lexicon.collection-export.v2'
            : 'lexicon.wordbook-export.v2',
        'exported_at': DateTime.now().toUtc().toIso8601String(),
        'release_allowed': false,
        'book': book,
        ...sources,
        if (collection) 'ordering': 'source_book_package_word_id',
        'items': completed,
        'payload': {'path': 'items.jsonl', 'bytes': bytes, 'sha256': digest},
        'includes': {
          'current_content': true,
          if (collection) 'reference_membership': true,
          'overlay': true,
          'learning_history': false,
          'external_media_bytes': false,
        },
      }),
      flush: true,
    );
    db.execute('COMMIT');
    db.dispose();
    databaseClosed = true;
    await onProgress?.call(completed);
    final destination = p.join(
      root,
      'lexicon-${const Uuid().v4()}.lexicon-export',
    );
    if (await FileSystemEntity.type(destination, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError('Export destination already exists');
    }
    await staging.rename(destination);
    staging = null;
    return LexiconWordbookExportV2(
      directory: destination,
      itemCount: completed,
      payloadBytes: bytes,
      payloadSha256: digest,
    );
  } finally {
    if (!databaseClosed) {
      if (!db.autocommit) db.execute('ROLLBACK');
      db.dispose();
    }
    // Only the private temporary directory created above belongs to this run.
    if (staging != null &&
        p.dirname(staging.path) == root &&
        p.basename(staging.path).startsWith('.lexicon-export-')) {
      if (!p.equals(await staging.resolveSymbolicLinks(), staging.path)) {
        throw StateError('Export cleanup directory boundary');
      }
      await staging.delete(recursive: true);
    }
  }
}

Map<String, Object?> _readExportBook(Database db, int wordbookId) {
  final sizes = db.select(
    'SELECT length(CAST(COALESCE(metadata_json,\'\') AS BLOB)) + '
    'length(CAST(name AS BLOB)) + length(CAST(path AS BLOB)) AS bytes '
    'FROM wordbooks WHERE id=?',
    [wordbookId],
  );
  if (sizes.length != 1 || (sizes.single['bytes'] as int) > 4 * 1024 * 1024) {
    throw StateError('Missing or oversized export book');
  }
  final rows = db.select(
    'SELECT b.*,w.name,w.path,w.metadata_json,w.schema_version,w.created_at,'
    '(SELECT count(*) FROM words WHERE wordbook_id=w.id '
    'AND ${_exportActiveScope(db, "id")}) AS item_count '
    'FROM v2_app_books b JOIN wordbooks w ON w.id=b.wordbook_id '
    'JOIN v2_active_content a ON a.book_id=b.book_id AND a.package_id=b.package_id '
    'AND a.generation=b.generation WHERE w.id=?',
    [wordbookId],
  );
  if (rows.isEmpty && usesReferencedWordbookScope(db, wordbookId)) {
    return _readExportCollection(db, wordbookId);
  }
  if (rows.length != 1) throw StateError('Canonical export book not available');
  return Map<String, Object?>.from(rows.single);
}

String _exportActiveScope(Database db, String column) {
  final versions = db.select('SELECT version FROM v2_app_catalog_meta');
  if (versions.length != 1) throw StateError('Invalid export catalog version');
  return switch (versions.single['version']) {
    1 => '1=1', // Existing isolated schema 1 has no retired members.
    2 || lexiconProjectedReferenceCatalogVersion =>
      '$column NOT IN (SELECT word_id FROM v2_app_retired_words)',
    _ => throw StateError('Unsupported export catalog version'),
  };
}

Future<(LexiconContentRepositoryV2, LexiconPackageManifestV2)>
_openExportPackage(
  Database db,
  String root,
  String bookId,
  String packageId,
) async {
  final directory = _exportPackageDirectory(db, root, bookId, packageId);
  final resolved = await Directory(directory).resolveSymbolicLinks();
  if (!p.isWithin(root, resolved) || !p.equals(directory, resolved)) {
    throw StateError('Export package directory boundary');
  }
  final manifest = await LexiconPackageManifestV2.read(directory);
  final content = await LexiconContentSelectionV2(
    bookId: bookId,
    packageId: packageId,
    generation: 1,
    directory: directory,
  ).open();
  return (content, manifest);
}

String _exportPackageDirectory(
  Database db,
  String root,
  String bookId,
  String packageId,
) {
  LexiconPackageManifestV2.identity(bookId);
  if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(packageId) ||
      db.select(
            'SELECT 1 FROM v2_content_packages WHERE book_id=? AND package_id=?',
            [bookId, packageId],
          ).length !=
          1) {
    throw StateError('Invalid or unregistered export package');
  }
  return p.join(root, 'versions', bookId, packageId);
}

Future<((int, int, String), Map<String, Object?>)> _writeExportContent(
  Database db,
  String resolvedRoot,
  Map<String, Object?> book,
  Directory staging,
  File payload,
  Future<void> Function(int)? onProgress,
) async {
  LexiconContentRepositoryV2? content;
  final collection = book['kind'] == 'reference_collection';
  try {
    final Map<String, Object?> sources;
    final (int, int, String) written;
    if (collection) {
      sources = {
        'source_packages': await _writeCollectionPackages(
          db,
          resolvedRoot,
          staging,
        ),
      };
      written = await _writeCollectionPayload(
        db,
        resolvedRoot,
        book,
        payload,
        onProgress,
      );
    } else {
      final opened = await _openExportPackage(
        db,
        resolvedRoot,
        book['book_id'] as String,
        book['package_id'] as String,
      );
      content = opened.$1;
      if (content.itemCount != book['item_count']) {
        throw StateError('Export item count mismatch');
      }
      sources = {'source_package': opened.$2.data};
      written = await _writeExportPayload(
        db,
        content,
        book,
        payload,
        onProgress,
      );
    }
    return (written, sources);
  } finally {
    content?.dispose();
  }
}

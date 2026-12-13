import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../models/reading_material.dart';
import '../../models/reading_progress.dart';
import '../../repositories/reading_library_store.dart';

class ReadingArchive {
  static const _format = 'study.reading.archive';
  static const maxBytes = 16 * 1024 * 1024;
  static const _fullBackupLimit = 64 * 1024 * 1024;

  static Uint8List encode(ReadingLibraryStore store) {
    final bytes = utf8.encode(
      jsonEncode({
        'format': _format,
        'version': 1,
        'materials': [
          for (final entry in store.readAll(maxBytes: maxBytes))
            {
              'material': jsonDecode(entry.material.encode()),
              'title': entry.title,
              'progress': jsonDecode(entry.progress.encode()),
            },
        ],
      }),
    );
    if (bytes.length > maxBytes) {
      throw const FormatException('Reading archive size');
    }
    return Uint8List.fromList(bytes);
  }

  /// null indicates a recognized archive whose version is not supported.
  static Future<List<SavedReading>?> previewStream(
    Stream<List<int>> stream,
  ) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (bytes.length + chunk.length > maxBytes) {
        throw const FormatException('Reading archive size');
      }
      bytes.add(chunk);
    }
    final data = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (data is! Map || data['format'] != _format || data['version'] is! int) {
      throw const FormatException('Invalid reading archive');
    }
    if (data['version'] != 1) return null;
    final entries = data['materials'];
    if (entries is! List) {
      throw const FormatException('Invalid reading entries');
    }
    return List.unmodifiable(entries.map(_decodeEntry));
  }

  static SavedReading _decodeEntry(Object? entry) {
    if (entry case {
      'material': final Map material,
      'title': final String title,
      'progress': final Map progress,
    } when title.trim().isNotEmpty && title.runes.length <= 160) {
      final reading = ReadingMaterial.decode(jsonEncode(material));
      return (
        material: reading,
        title: title.trim(),
        progress: ReadingProgress.decode(jsonEncode(progress), reading),
      );
    }
    throw const FormatException('Invalid reading archive entry');
  }

  static List<SavedReading> snapshot(Database database) =>
      ReadingLibraryStore.exists(database)
      ? ReadingLibraryStore(database).readAll(maxBytes: _fullBackupLimit)
      : const [];

  static String digest(List<SavedReading> readings) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            for (final row in readings)
              [
                row.material.id,
                row.material.digest,
                row.title,
                row.progress.encode(),
              ],
          ]),
        ),
      )
      .toString();

  static String restoreSourceDigest(Database current) =>
      _readSnapshot(current, () {
        final store = ReadingLibraryStore(current);
        return _restoreDigest(snapshot(current), store);
      });

  static String _restoreDigest(
    List<SavedReading> readings,
    ReadingLibraryStore store,
  ) => '${digest(readings)}:${store.draftRestoreDigest()}';

  static T _readSnapshot<T>(Database db, T Function() read) {
    db.execute('SAVEPOINT reading_restore_source');
    try {
      return read();
    } finally {
      db.execute('RELEASE reading_restore_source');
    }
  }

  /// Current materials win on duplicates. Drafts are carried forward only
  /// from the device's current library into the private restore candidate.
  static ({int readings, String sourceDigest}) mergeRestoredDatabase(
    Database database,
    Database current,
  ) => _readSnapshot(current, () {
    final existing = snapshot(current);
    final currentStore = ReadingLibraryStore(current);
    final sourceDigest = _restoreDigest(existing, currentStore);
    final incoming = snapshot(database);
    database.execute('PRAGMA foreign_keys=ON');
    database.execute('BEGIN IMMEDIATE');
    try {
      ReadingLibraryStore.createSchema(database);
      final store = ReadingLibraryStore(database);
      var count = incoming.length;
      if (existing.isNotEmpty) {
        database.execute('DELETE FROM ${ReadingLibraryStore.table}');
        count = store.merge(existing.followedBy(incoming)).toSet().length;
      }
      store.restoreLocalDraftsFrom(currentStore);
      database.execute('COMMIT');
      return (readings: count, sourceDigest: sourceDigest);
    } catch (_) {
      if (!database.autocommit) database.execute('ROLLBACK');
      rethrow;
    }
  });
}

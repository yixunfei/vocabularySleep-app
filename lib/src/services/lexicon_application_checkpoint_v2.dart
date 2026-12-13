import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../repositories/practice_writer_ownership.dart';
import 'lexicon_shadow_audit_v2.dart';

// Sealed, explicit isolated checkpoints shared by state replay and rollback.
Future<String> requireLexiconCheckpointFileV2(String path) async {
  final file = File(path).absolute;
  if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file ||
      !p.equals(file.path, await file.resolveSymbolicLinks())) {
    throw StateError('Checkpoint requires regular canonical file');
  }
  return file.path;
}

Future<Map<String, Object?>> lexiconCheckpointEvidenceV2(String path) async => {
  'bytes': await File(path).length(),
  'sha256': (await sha256.bind(File(path).openRead()).first).toString(),
};

Future<void> verifyLexiconCheckpointFileV2(String path, Map expected) async {
  await requireLexiconCheckpointFileV2(path);
  for (final suffix in ['-wal', '-shm', '-journal']) {
    if (await FileSystemEntity.type('$path$suffix', followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError('Checkpoint input must be sealed');
    }
  }
  if (jsonEncode(await lexiconCheckpointEvidenceV2(path)) !=
      jsonEncode(expected)) {
    throw StateError('Checkpoint file changed');
  }
}

class LexiconApplicationCheckpointV2 {
  LexiconApplicationCheckpointV2._(
    this.path,
    this.owner,
    this.db,
    this.audit,
    this.evidence,
  );
  final String path;
  final PracticeWriterOwnership owner;
  final Database db;
  final Map<String, Object?> audit, evidence;

  static Future<LexiconApplicationCheckpointV2> open(
    String path, {
    bool allowPracticeWriterLease = false,
  }) => _open(
    path,
    (db) => auditLexiconApplicationStateV2(
      db,
      allowPracticeWriterLease: allowPracticeWriterLease,
    ),
  );

  static Future<LexiconApplicationCheckpointV2> openHistorical(String path) =>
      _open(path, auditLexiconHistoricalApplicationStateV2);

  static Future<LexiconApplicationCheckpointV2> _open(
    String path,
    Map<String, Object?> Function(Database) auditSnapshot,
  ) async {
    final regular = await requireLexiconCheckpointFileV2(path);
    final owner = PracticeWriterOwnership.acquire(regular);
    Database? db;
    try {
      final evidence = await lexiconCheckpointEvidenceV2(regular);
      await verifyLexiconCheckpointFileV2(regular, evidence);
      db = sqlite3.open(regular, mode: OpenMode.readOnly)
        ..execute('PRAGMA foreign_keys=ON')
        ..execute('BEGIN');
      if (db.select('PRAGMA journal_mode').single.values.single != 'delete') {
        throw StateError(
          'Checkpoint requires closed DELETE-journal checkpoints',
        );
      }
      if (db
          .select('PRAGMA table_list')
          .any(
            (row) =>
                row['schema'] == 'main' &&
                {'virtual', 'shadow'}.contains(row['type']),
          )) {
        throw StateError('Checkpoint requires ordinary SQLite tables');
      }
      final audit = auditSnapshot(db);
      return LexiconApplicationCheckpointV2._(
        regular,
        owner,
        db,
        audit,
        evidence,
      );
    } catch (_) {
      db?.dispose();
      owner.close();
      rethrow;
    }
  }

  Future<void> verify() => verifyLexiconCheckpointFileV2(path, evidence);
  void close() {
    db.dispose();
    owner.close();
  }
}

Object? decodeLexiconTypedCellV2(List cell) {
  if (cell.isEmpty ||
      (cell.first == 'null' ? cell.length != 1 : cell.length != 2)) {
    throw const FormatException('Invalid typed checkpoint cell');
  }
  switch (cell.first) {
    case 'null':
      return null;
    case 'integer':
      return int.parse(cell[1] as String);
    case 'real':
      final bytes = base64Decode(cell[1] as String);
      if (bytes.length != 8) {
        throw const FormatException('Invalid real checkpoint cell');
      }
      return ByteData.sublistView(bytes).getFloat64(0, Endian.big);
    case 'text':
    case 'blob':
      return base64Decode(cell[1] as String);
    default:
      throw const FormatException('Unknown typed checkpoint cell');
  }
}

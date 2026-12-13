import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import '../models/reading_draft.dart';
import '../models/reading_material.dart';
import '../models/reading_progress.dart';

part 'reading_library_drafts.dart';

enum ReadingLibraryOrder { newest, recentlyOpened }

/// Material payload, progress and target index are committed together.
class ReadingLibraryStore {
  ReadingLibraryStore(this._db);

  final Database _db;
  late final _drafts = _ReadingDraftStorage(_db);
  static const table = 'study_reading_material_v1';
  static const indexTable = 'study_reading_target_v1';
  static const draftTable = 'study_reading_draft_v1';
  static const pageSize = 30;

  static bool exists(Database db) {
    final tables = db.select(
      '''
      SELECT name,type FROM pragma_table_list
      WHERE schema='main' AND name IN (?,?)
    ''',
      [table, indexTable],
    );
    if (tables.isEmpty) return false;
    if (tables.length != 2 ||
        tables.any((row) => row['type'] != 'table') ||
        db
            .select(
              '''
          SELECT 1 FROM main.sqlite_schema
          WHERE type='trigger' AND tbl_name IN (?,?)
        ''',
              [table, indexTable],
            )
            .isNotEmpty) {
      throw const FormatException('Invalid reading library schema');
    }
    return true;
  }

  static void createSchema(Database db) {
    db.execute('SAVEPOINT reading_schema');
    try {
      db.execute('''
        CREATE TABLE IF NOT EXISTS $table (
          id TEXT PRIMARY KEY,
          digest TEXT NOT NULL UNIQUE,
          title TEXT NOT NULL,
          payload TEXT NOT NULL,
          source TEXT NOT NULL,
          created_at INTEGER NOT NULL,
          opened_at INTEGER NOT NULL,
          status INTEGER NOT NULL,
          progress TEXT NOT NULL,
          language TEXT,
          genre TEXT,
          target_words TEXT
        );
        CREATE TABLE IF NOT EXISTS $indexTable (
          material_id TEXT NOT NULL REFERENCES $table(id) ON DELETE CASCADE,
          target_index INTEGER NOT NULL,
          word TEXT NOT NULL,
          PRIMARY KEY(material_id, target_index)
        );
        CREATE INDEX IF NOT EXISTS study_reading_date ON $table(created_at DESC, id);
        CREATE INDEX IF NOT EXISTS study_reading_last_open ON $table(opened_at DESC, id);
      ''');
      _ReadingDraftStorage.createSchema(db);
      if (!db
          .select('PRAGMA table_info($table)')
          .any((row) => row['name'] == 'language')) {
        _backfillSummaries(db);
      }
      db.execute('RELEASE reading_schema');
    } catch (_) {
      if (!db.autocommit) {
        db.execute('ROLLBACK TO reading_schema');
        db.execute('RELEASE reading_schema');
      }
      rethrow;
    }
  }

  static void _backfillSummaries(Database db) {
    db.execute('''
      ALTER TABLE $table ADD COLUMN language TEXT;
      ALTER TABLE $table ADD COLUMN genre TEXT;
      ALTER TABLE $table ADD COLUMN target_words TEXT;
      UPDATE $table SET
        language=json_extract(payload,'\$.language'),
        genre=json_extract(payload,'\$.genre'),
        target_words=(
          SELECT json_group_array(word) FROM (
            SELECT CASE WHEN type='object' THEN json_extract(value,'\$.word') END AS word
            FROM json_each($table.payload,'\$.targets') ORDER BY CAST(key AS INTEGER)
          )
        )
      WHERE json_valid(payload);
    ''');
  }

  String? draft() => loadDraft()?.payload;

  bool get hasDraft => draftCount > 0;

  int get draftCount => _drafts.count;

  StoredReadingDraft? loadDraft({String? id}) => _drafts.load(id);

  List<ReadingDraftListItem> listDrafts({
    required int offset,
    required int limit,
  }) => _drafts.list(offset, limit);

  ReadingDraftRevision saveDraft(
    String payload, {
    ReadingDraftRevision? previous,
  }) => _drafts.save(payload, previous);

  void deleteDraft(ReadingDraftRevision revision) => _drafts.delete(revision);

  String draftRestoreDigest() => _drafts.restoreDigest();

  /// The destination is a private candidate inside the full restore transaction.
  void restoreLocalDraftsFrom(ReadingLibraryStore current) =>
      _drafts.replaceForRestore(current._drafts);

  ({ReadingDraft draft, ReadingDraftRevision version, SavedReading reading})
  saveDraftCandidate(
    ReadingDraft draft, {
    required ReadingDraftRevision? previous,
    ReadingProgress? opened,
  }) {
    final material = draft.candidate?.material;
    if (material == null) throw StateError('Reading draft has no candidate');
    _db.execute('SAVEPOINT reading_candidate');
    try {
      final id = save(material, progress: opened);
      final reading = load(id)!;
      final progress = opened == null
          ? reading.progress
          : reading.progress.copyWith(
              openedAt: opened.openedAt,
              status: reading.progress.status == ReadingStatus.unread
                  ? ReadingStatus.reading
                  : reading.progress.status,
            );
      if (opened != null) updateProgress(reading.material, progress);
      final promoted = draft.promoteCandidate(reading.material);
      final version = saveDraft(promoted.encode(), previous: previous);
      _db.execute('RELEASE reading_candidate');
      return (
        draft: promoted,
        version: version,
        reading: (
          material: reading.material,
          title: reading.title,
          progress: progress,
        ),
      );
    } catch (_) {
      if (!_db.autocommit) {
        _db.execute('ROLLBACK TO reading_candidate');
        _db.execute('RELEASE reading_candidate');
      }
      rethrow;
    }
  }

  List<ReadingLibraryItem> list({
    String query = '',
    ReadingStatus? status,
    int offset = 0,
    int limit = pageSize,
    ReadingLibraryOrder order = ReadingLibraryOrder.newest,
    bool recent = false,
  }) {
    final match = query.trim().toLowerCase();
    final byLastOpened = recent || order == ReadingLibraryOrder.recentlyOpened;
    return [
      for (final row in _db.select(
        '''
        SELECT id,digest,title,language,genre,target_words,source,created_at,status FROM $table
        WHERE (? IS NULL OR status=?) AND (?=0 OR opened_at>0)
          AND (?='' OR EXISTS (
            SELECT 1 FROM $indexTable t
            WHERE t.material_id=$table.id AND instr(t.word,?)>0
          ))
        ORDER BY ${byLastOpened ? 'opened_at DESC,' : ''}created_at DESC,id
        LIMIT ? OFFSET ?
      ''',
        [
          status?.index,
          status?.index,
          recent ? 1 : 0,
          match,
          match,
          recent ? 1 : limit,
          offset,
        ],
      ))
        (
          id: row['id'] as String,
          digest: row['digest'] as String,
          title: row['title'] as String,
          language: row['language'] as String? ?? 'und',
          genre: ReadingGenre.values.asNameMap()[row['genre']],
          targetWords: _decodeTargetWords(row['target_words'] as String?),
          source: ReadingMaterialSource.values.byName(row['source'] as String),
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            row['created_at'] as int,
            isUtc: true,
          ),
          status: ReadingStatus.values[row['status'] as int],
        ),
    ];
  }

  SavedReading? load(String id) {
    final rows = _db.select('SELECT * FROM $table WHERE id=?', [id]);
    return rows.isEmpty ? null : _decodeRow(rows.single);
  }

  String? savedIdFor(ReadingMaterial material) =>
      _db.select('SELECT id FROM $table WHERE digest=?', [
            material.digest,
          ]).firstOrNull?['id']
          as String?;

  List<SavedReading> readAll({required int maxBytes}) {
    final rows = _db.select('''
      SELECT coalesce(sum(length(CAST(payload AS BLOB)) +
        length(CAST(progress AS BLOB)) + length(CAST(title AS BLOB)) + 128),0) AS bytes
      FROM $table
    ''');
    if ((rows.single['bytes'] as int) > maxBytes) {
      throw const FormatException('Reading library exceeds portable size');
    }
    final entries = _db
        .select('SELECT * FROM $table ORDER BY id')
        .map(_decodeRow)
        .toList();
    final storedTargets = _db.select('''
      SELECT material_id,target_index,word FROM $indexTable
      ORDER BY material_id,target_index
    ''').iterator;
    for (final entry in entries) {
      for (final (index, target) in entry.material.targets.indexed) {
        if (!storedTargets.moveNext() ||
            storedTargets.current['material_id'] != entry.material.id ||
            storedTargets.current['target_index'] != index ||
            storedTargets.current['word'] != target.word.toLowerCase()) {
          throw const FormatException('Inconsistent reading target index');
        }
      }
    }
    if (storedTargets.moveNext()) {
      throw const FormatException('Inconsistent reading target index');
    }
    return entries;
  }

  String save(ReadingMaterial material, {ReadingProgress? progress}) => merge([
    (
      material: material,
      title: material.title,
      progress: progress ?? ReadingProgress(),
    ),
  ]).single;

  List<String> merge(Iterable<SavedReading> readings) {
    final validated = [
      for (final entry in readings)
        (
          material: ReadingMaterial.decode(entry.material.encode()),
          title: _checkedTitle(entry.title),
          progress: ReadingProgress.decode(
            entry.progress.encode(),
            entry.material,
          ),
        ),
    ];
    _db.execute('SAVEPOINT reading_merge');
    try {
      final ids = validated.map(_insert).toList();
      _db.execute('RELEASE reading_merge');
      return ids;
    } catch (_) {
      if (!_db.autocommit) {
        _db.execute('ROLLBACK TO reading_merge');
        _db.execute('RELEASE reading_merge');
      }
      rethrow;
    }
  }

  String _insert(SavedReading entry) {
    var material = entry.material;
    final digest = material.digest;
    final duplicate = savedIdFor(material);
    if (duplicate != null) return duplicate;
    if (_db.select('SELECT 1 FROM $table WHERE id=?', [
      material.id,
    ]).isNotEmpty) {
      material = material.withId(const Uuid().v4());
    }
    final progress = entry.progress;
    _db.execute(
      '''
      INSERT INTO $table(
        id,digest,title,payload,source,created_at,opened_at,status,progress,language,genre,target_words
      ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
    ''',
      [
        material.id,
        digest,
        entry.title,
        material.encode(),
        material.source.name,
        material.createdAt.millisecondsSinceEpoch,
        progress.openedAt,
        progress.status.index,
        progress.encode(),
        material.language,
        material.genre?.name,
        _encodeTargetWords(material),
      ],
    );
    for (final (index, target) in material.targets.indexed) {
      _db.execute('INSERT INTO $indexTable VALUES(?,?,?)', [
        material.id,
        index,
        target.word.toLowerCase(),
      ]);
    }
    return material.id;
  }

  void updateProgress(ReadingMaterial material, ReadingProgress progress) {
    final encoded = progress.encode();
    ReadingProgress.decode(encoded, material);
    _db.execute(
      'UPDATE $table SET opened_at=?,status=?,progress=? WHERE id=? AND digest=?',
      [
        progress.openedAt,
        progress.status.index,
        encoded,
        material.id,
        material.digest,
      ],
    );
    _checkMaterialWrite();
  }

  void rename(String id, String title, {required String expectedDigest}) {
    _db.execute('UPDATE $table SET title=? WHERE id=? AND digest=?', [
      _checkedTitle(title),
      id,
      expectedDigest,
    ]);
    _checkMaterialWrite();
  }

  void delete(String id, {required String expectedDigest}) {
    _db.execute('DELETE FROM $table WHERE id=? AND digest=?', [
      id,
      expectedDigest,
    ]);
    _checkMaterialWrite();
  }

  void _checkMaterialWrite() {
    if (_db.updatedRows != 1) throw StateError('Reading material changed');
  }

  static String _checkedTitle(String value) {
    final title = value.trim();
    if (title.isEmpty || title.runes.length > 160) {
      throw const FormatException('Invalid reading title');
    }
    return title;
  }

  static SavedReading _decodeRow(Row row) {
    final material = ReadingMaterial.decode(row['payload'] as String);
    final progress = ReadingProgress.decode(
      row['progress'] as String,
      material,
    );
    if (material.id != row['id'] ||
        material.digest != row['digest'] ||
        material.source.name != row['source'] ||
        material.createdAt.millisecondsSinceEpoch != row['created_at'] ||
        progress.status.index != row['status'] ||
        progress.openedAt != row['opened_at'] ||
        (row.containsKey('language') && !_matchesSummary(row, material))) {
      throw const FormatException('Inconsistent reading row');
    }
    return (
      material: material,
      title: _checkedTitle(row['title'] as String),
      progress: progress,
    );
  }

  static bool _matchesSummary(Row row, ReadingMaterial material) =>
      row['language'] == material.language &&
      row['genre'] == material.genre?.name &&
      jsonEncode(_decodeTargetWords(row['target_words'] as String?)) ==
          _encodeTargetWords(material);

  static String _encodeTargetWords(ReadingMaterial material) =>
      jsonEncode([for (final target in material.targets) target.word]);

  static List<String> _decodeTargetWords(String? encoded) => encoded == null
      ? const []
      : List.unmodifiable((jsonDecode(encoded) as List).cast<String>());
}

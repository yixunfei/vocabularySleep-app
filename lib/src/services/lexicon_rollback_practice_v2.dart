import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../models/lexicon_entry_v2.dart';
import '../models/lexicon_overlay_v2.dart';
import '../models/lexicon_package_media_reference_v2.dart';
import '../models/lexicon_practice_content_snapshot_v2.dart';
import '../models/lexicon_revision_v2.dart';
import '../models/word_field.dart';
import '../models/word_entry.dart';
import '../repositories/lexicon_user_store_v2.dart';
import '../repositories/practice_pinned_content_source.dart';
import '../repositories/rollback_practice_content_store_v2.dart';
import 'database_service_native.dart';
import 'lexicon_application_checkpoint_v2.dart';
import 'lexicon_word_projection_v2.dart';

/// Read-only historical content. It never resolves a pin against current words.
class LexiconRollbackPracticeV2 {
  LexiconRollbackPracticeV2._(this._db, this._root);
  final Database _db;
  final String _root;

  static Future<LexiconRollbackPracticeV2> open(String directory) async {
    final root = await Directory(directory).resolveSymbolicLinks();
    final application = sqlite3.open(
      await requireLexiconCheckpointFileV2(p.join(root, 'application.sqlite')),
      mode: OpenMode.readOnly,
    );
    try {
      assertIsolatedApplicationConnection(application);
      assertCompletedLexiconAdoption(application);
    } finally {
      application.dispose();
    }
    final manifestFile = File(
      await requireLexiconCheckpointFileV2(p.join(root, 'rollback.json')),
    );
    if (await manifestFile.length() > 8 * 1024 * 1024) {
      throw StateError('Rollback manifest limit');
    }
    final manifest = jsonDecode(await manifestFile.readAsString()) as Map;
    if (manifest['format'] != 'lexicon.legacy-rollback.v4') {
      throw StateError('Unsupported rollback practice artifact');
    }
    final evidence = (manifest['dependencies'] as Map)['practice'] as Map;
    final file = await requireLexiconCheckpointFileV2(
      p.join(root, 'practice.sqlite'),
    );
    await verifyLexiconCheckpointFileV2(
      file,
      Map<String, Object?>.from(evidence['file'] as Map),
    );
    final db = sqlite3.open(file, mode: OpenMode.readOnly);
    try {
      db.execute('BEGIN');
      final meta = db.select('SELECT version FROM meta');
      if (meta.length != 1 ||
          meta.single['version'] != 1 ||
          db.select('PRAGMA integrity_check').single.values.single != 'ok' ||
          db.select('PRAGMA foreign_key_check').isNotEmpty) {
        throw StateError('Invalid frozen practice store');
      }
      return LexiconRollbackPracticeV2._(db, root);
    } catch (_) {
      db.dispose();
      rethrow;
    }
  }

  void close() => _db.dispose();

  T _readApplication<T>(T Function(Database) action) {
    final db = sqlite3.open(
      p.join(_root, 'application.sqlite'),
      mode: OpenMode.readOnly,
    );
    try {
      db.execute('BEGIN');
      assertCompletedLexiconAdoption(db);
      return action(db);
    } finally {
      db.dispose();
    }
  }

  LexiconPracticeContentSnapshotV2 snapshot(String id) =>
      _readApplication((app) {
        final source = PracticePinnedContentSource.snapshot(app, id);
        return source.fresh
            ? RollbackPracticeContentStoreV2(app).snapshot(id)
            : _snapshot(app, id);
      });

  List<WordEntry> wordPage(
    String id, {
    required int offset,
    required int limit,
    required LexiconFieldLabelV2 fieldLabel,
  }) => _readApplication((app) {
    if (offset < 0 || limit < 1 || limit > 60) {
      throw ArgumentError('Invalid rollback practice page');
    }
    final source = PracticePinnedContentSource.snapshot(app, id);
    if (source.fresh) {
      return RollbackPracticeContentStoreV2(
        app,
      ).page(id, offset: offset, limit: limit);
    }
    final length = _snapshot(app, id).length;
    final positions = List.generate(
      (length - offset).clamp(0, limit),
      (i) => offset + i,
    );
    return List.unmodifiable(
      _positions(app, id, positions, fieldLabel).map((p) => p.word),
    );
  });

  List<WordEntry> wordPositions(
    String id,
    List<int> positions, {
    required LexiconFieldLabelV2 fieldLabel,
  }) => _readApplication((app) {
    final source = PracticePinnedContentSource.snapshot(app, id);
    return source.fresh
        ? RollbackPracticeContentStoreV2(app).positions(id, positions)
        : List.unmodifiable(
            _positions(app, id, positions, fieldLabel).map((p) => p.word),
          );
  });

  LexiconPracticeContentSnapshotV2 _snapshot(Database app, String id) {
    final rows = app.select(
      'SELECT snapshot_id,wordbook_id,item_count,scope_kind FROM v2_practice_content_snapshots WHERE snapshot_id=?',
      [id],
    );
    if (rows.length != 1) throw StateError('Missing frozen practice snapshot');
    final row = rows.single;
    final scope = row['scope_kind'] as String;
    return LexiconPracticeContentSnapshotV2.fromJson({
      'id': row['snapshot_id'],
      'wordbookId': row['wordbook_id'],
      'length': row['item_count'],
      if (scope != 'wordbook') 'scope': scope,
    });
  }

  List<LexiconWordProjectionV2> page(
    String id, {
    required int offset,
    required int limit,
    required LexiconFieldLabelV2 fieldLabel,
  }) {
    final meta = _readApplication((app) => _snapshot(app, id));
    if (offset < 0 || limit < 1 || limit > 60) {
      throw ArgumentError('Invalid frozen practice page');
    }
    return positions(
      id,
      List.generate((meta.length - offset).clamp(0, limit), (i) => offset + i),
      fieldLabel: fieldLabel,
    );
  }

  List<LexiconWordProjectionV2> positions(
    String id,
    List<int> positions, {
    required LexiconFieldLabelV2 fieldLabel,
  }) => _readApplication((app) => _positions(app, id, positions, fieldLabel));

  List<LexiconWordProjectionV2> _positions(
    Database app,
    String id,
    List<int> positions,
    LexiconFieldLabelV2 fieldLabel,
  ) {
    final meta = _snapshot(app, id);
    if (positions.length > 60 ||
        positions.any((i) => i < 0 || i >= meta.length)) {
      throw ArgumentError('Invalid frozen practice positions');
    }
    final result = <LexiconWordProjectionV2>[];
    var bytes = 0;
    for (final index in positions) {
      final mappings = app.select(
        '''SELECT i.*,m.frozen_snapshot_id,m.frozen_question_index FROM v2_practice_content_items i
        JOIN lexicon_rollback_practice_positions m USING(snapshot_id,question_index)
        WHERE i.snapshot_id=? AND i.question_index=?''',
        [id, index],
      );
      if (mappings.length != 1) {
        throw StateError('Missing frozen practice mapping');
      }
      final mapping = mappings.single;
      final frozenPosition = [
        mapping['frozen_snapshot_id'],
        mapping['frozen_question_index'],
      ];
      final sizes = _db.select(
        'SELECT length(CAST(content_json AS BLOB))+length(CAST(media_json AS BLOB))+length(CAST(source_json AS BLOB))+length(CAST(binding_json AS BLOB)) bytes FROM items WHERE snapshot_id=? AND question_index=?',
        frozenPosition,
      );
      if (sizes.length != 1) {
        throw StateError('Missing frozen practice position');
      }
      bytes += sizes.single['bytes'] as int;
      if (bytes > 8 * 1024 * 1024) {
        throw const PracticeContentPageLimitException();
      }
      final row = _db
          .select(
            'SELECT * FROM items WHERE snapshot_id=? AND question_index=?',
            frozenPosition,
          )
          .single;
      final source = jsonDecode(row['source_json'] as String) as Map;
      if (const [
        'word_id',
        'study_id',
        'package_id',
        'revision',
        'ordinal',
        'gloss_language',
        'overlay_version',
        'overlay_revision',
        'overlay_event_id',
      ].any((key) => mapping[key] != source[key])) {
        throw StateError('Frozen practice mapping changed content reference');
      }
      final projection = decodeRollbackPracticeItemV2(
        row,
        root: _root,
        fieldLabel: fieldLabel,
      );
      bytes += utf8.encode(jsonEncode(projection.word.toJsonMap())).length;
      if (bytes > 8 * 1024 * 1024) {
        throw const PracticeContentPageLimitException();
      }
      result.add(projection);
    }
    return List.unmodifiable(result);
  }
}

/// Also used before publication to validate stored content and identity together.
LexiconWordProjectionV2 decodeRollbackPracticeItemV2(
  Map row, {
  required String root,
  required LexiconFieldLabelV2 fieldLabel,
}) {
  final source = jsonDecode(row['source_json'] as String) as Map;
  final binding = LexiconStudyBindingV2.fromJson(
    jsonDecode(row['binding_json'] as String) as Map,
  );
  final content = LexiconEntryV2.fromJson(
    Map<String, Object?>.from(jsonDecode(row['content_json'] as String) as Map),
  );
  if (source['snapshot_id'] != row['snapshot_id'] ||
      source['question_index'] != row['question_index'] ||
      source['word_id'] != binding.localId ||
      source['study_id'] != binding.studyId ||
      source['revision'] != content.revision ||
      binding.entryId != content.entryId ||
      row['content_sha256'] != lexiconContentRevisionV2(content.data)) {
    throw StateError('Frozen practice content identity changed');
  }
  final pin = LexiconOverlayPinV2(
    version: source['overlay_version'] as int,
    revision: source['overlay_revision'] as String?,
    eventId: source['overlay_event_id'] as String?,
  );
  final media = jsonDecode(row['media_json'] as String) as Map;
  return LexiconWordProjectionV2.fromView(
    view: LexiconUserViewV2(
      LexiconOverlayResolution(content, []),
      pin.version,
      pin.revision,
    ),
    binding: binding,
    wordbookId: row['source_wordbook_id'] as int,
    ordinal: source['ordinal'] as int,
    glossLanguage: source['gloss_language'] as String,
    packageId: source['package_id'] as String,
    fieldLabel: fieldLabel,
    resolveMedia: (reference) {
      final value = media[jsonEncode(reference)];
      if (value is! Map) throw StateError('Missing frozen practice media');
      final relative = value['source'] as String;
      final path = p.normalize(p.join(root, relative));
      final withinFrozenMedia = p.isWithin(
        p.join(root, 'content', 'media'),
        path,
      );
      final packaged = LexiconPackageMediaReferenceV2.isLocal(reference)
          ? LexiconPackageMediaReferenceV2.fromReference(reference)
          : null;
      final matchesVersion =
          packaged != null &&
          p.isWithin(p.join(root, 'content', 'versions'), path) &&
          p.equals(
            path,
            p.join(
              root,
              'content',
              'versions',
              binding.bookId,
              source['package_id'] as String,
              packaged.path,
            ),
          ) &&
          value['type'] == packaged.type &&
          value['mimeType'] == packaged.mime;
      if (p.isAbsolute(relative) ||
          (packaged == null ? !withinFrozenMedia : !matchesVersion)) {
        throw StateError('Frozen practice media escapes candidate');
      }
      return WordFieldMediaItem.fromJsonMap({...value, 'source': path});
    },
  );
}

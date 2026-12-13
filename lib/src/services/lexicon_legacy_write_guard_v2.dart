import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database_application_schema.dart';
import 'lexicon_shadow_audit_v2.dart';

part 'lexicon_legacy_write_scope_v2.dart';

const _wordColumns = {
  'entry_uid',
  'word',
  'meaning',
  'primary_gloss',
  'search_word',
  'search_meaning',
  'search_details',
  'search_word_compact',
  'search_details_compact',
  'schema_version',
  'source_payload_json',
  'sort_index',
  'extension_json',
  'entry_json',
};
const _knownFields = <String, Set<String>>{
  'word_fields': {
    'id',
    'word_id',
    'field_key',
    'field_label',
    'field_value_json',
    'style_json',
    'sort_order',
  },
  'word_field_styles': {
    'word_field_id',
    'background_hex',
    'border_hex',
    'text_hex',
    'accent_hex',
  },
  'word_field_tags': {'id', 'word_field_id', 'tag', 'sort_order'},
  'word_field_media': {
    'id',
    'word_field_id',
    'media_type',
    'media_source',
    'media_label',
    'mime_type',
    'sort_order',
  },
};
const _sequences = {'word_fields', 'word_field_tags', 'word_field_media'};

/// Audits protected rows/cells, not just total counts. A field deletion with
/// unknown cells, an FK cascade or a trigger writing another domain must fail.
class LexiconLegacyWriteGuardV2 {
  LexiconLegacyWriteGuardV2._(
    this.wordId,
    this.before,
    this.owned,
    this.sequences,
    this._scope,
  );
  final int wordId;
  final Map<String, Object?>? before;
  final Map<String, Set<int>> owned;
  final Map<String, Row> sequences;
  final LexiconLegacyWriteScopeV2? _scope;
  late final Map<String, String> protected;

  static LexiconLegacyWriteGuardV2 capture(
    Database db,
    int wordId, {
    LexiconLegacyWriteScopeV2? scope,
  }) {
    scope?._requireCurrent(db);
    final audit = scope == null ? auditLexiconShadowInputV2(db) : null;
    final owned = <String, Set<int>>{};
    for (final table in _knownFields.keys) {
      final predicate = table == 'word_fields'
          ? 'word_id=?'
          : 'word_field_id IN (SELECT id FROM word_fields WHERE word_id=?)';
      final count =
          db.select('SELECT count(*) AS n FROM $table WHERE $predicate', [
                wordId,
              ]).single['n']
              as int;
      if (count > 50000) {
        throw StateError('Legacy rollback child inventory limit');
      }
      if (audit != null) {
        final key = table == 'word_field_styles' ? 'word_field_id' : 'id';
        owned[table] = db
            .select('SELECT $key FROM $table WHERE $predicate', [wordId])
            .map((r) => r[key] as int)
            .toSet();
      }
    }
    final sequences = <String, Row>{
      for (final row in db.select('SELECT rowid,name,seq FROM sqlite_sequence'))
        row['name'] as String: row,
    };
    final guard = LexiconLegacyWriteGuardV2._(
      wordId,
      audit,
      owned,
      sequences,
      scope,
    );
    if (audit != null) guard.protected = guard._protected(db, audit);
    return guard;
  }

  void verifyWrittenColumns(Iterable<String> columns) {
    if (!columns.every(_wordColumns.contains)) {
      throw StateError('Legacy rollback word column outside write scope');
    }
  }

  void verify(Database db) {
    final original = before;
    if (original != null) {
      final after = auditLexiconShadowInputV2(db);
      for (final key in ['schema_sha256', 'user_version', 'application_id']) {
        if (original[key] != after[key]) {
          throw StateError('Legacy rollback changed application schema');
        }
      }
      if (jsonEncode(protected) != jsonEncode(_protected(db, after))) {
        throw StateError('Legacy rollback changed protected application data');
      }
    }
    for (final name in _sequences) {
      final old = sequences[name];
      final current = db.select(
        'SELECT rowid,name,seq FROM sqlite_sequence WHERE name=?',
        [name],
      );
      final maximum =
          db.select('SELECT coalesce(max(id),0) AS n FROM $name').single['n']
              as int;
      final expected = math.max((old?['seq'] as int?) ?? 0, maximum);
      if (current.isEmpty
          ? expected != 0
          : current.single['seq'] != expected ||
                (old != null && current.single['rowid'] != old['rowid'])) {
        throw StateError(
          'Legacy rollback allocation sequence changed unexpectedly',
        );
      }
    }
    _scope?._advance(db);
  }

  Map<String, String> _protected(Database db, Map audit) {
    final fields = db
        .select('SELECT id FROM word_fields WHERE word_id=?', [wordId])
        .map((r) => r['id'] as int)
        .toSet();
    final output = <String, String>{};
    for (final entry in (audit['tables'] as Map).entries) {
      final name = entry.key as String, metadata = entry.value as Map;
      if (name != 'words' &&
          !_knownFields.containsKey(name) &&
          name != 'sqlite_sequence') {
        output[name] = jsonEncode(metadata);
        continue;
      }
      final digest = _GuardDigest();
      final sink = sha256.startChunkedConversion(digest);
      try {
        final columns = [
          if (metadata['rowid'] != null) metadata['rowid'] as String,
          ...(metadata['columns'] as List).cast<String>(),
        ];
        for (final encoded in readLexiconApplicationTableV2(
          db,
          name,
          metadata,
        )) {
          final cells = (jsonDecode(encoded) as List).cast<List>();
          int id(String column) =>
              int.parse(cells[columns.indexOf(column)][1] as String);
          if (name == 'sqlite_sequence') {
            final sequenceName = utf8.decode(
              base64Decode(cells[columns.indexOf('name')][1] as String),
            );
            if (_sequences.contains(sequenceName)) continue;
          }
          Object? record = cells;
          if (name == 'words' && id('id') == wordId) {
            record = {
              for (var i = 0; i < columns.length; i++)
                if (!_wordColumns.contains(columns[i])) columns[i]: cells[i],
            };
          } else if (_knownFields.containsKey(name)) {
            final isField = name == 'word_fields';
            final parent = id(isField ? 'word_id' : 'word_field_id');
            if (isField ? parent == wordId : fields.contains(parent)) {
              final key = name == 'word_field_styles' ? 'word_field_id' : 'id';
              final known = _knownFields[name]!;
              final unknown = (metadata['columns'] as List)
                  .cast<String>()
                  .where((c) => !known.contains(c))
                  .toSet();
              if (!owned[name]!.contains(id(key)) || unknown.isEmpty) continue;
              record = {
                for (var i = 0; i < columns.length; i++)
                  if (unknown.contains(columns[i]) ||
                      columns[i] == key ||
                      columns[i] == (isField ? 'word_id' : 'word_field_id'))
                    columns[i]: cells[i],
              };
            }
          }
          sink.add(utf8.encode('${jsonEncode(record)}\n'));
        }
      } finally {
        sink.close();
      }
      output[name] = digest.value!;
    }
    return output;
  }
}

class _GuardDigest implements Sink<Digest> {
  String? value;
  @override
  void add(Digest digest) => value = digest.toString();
  @override
  void close() {}
}

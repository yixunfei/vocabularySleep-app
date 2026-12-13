part of 'database_service_native.dart';

extension AppDatabaseServiceSchema on AppDatabaseService {
  void _createTables() => createApplicationSchema(_db);

  void _applySchemaMigrations() {
    final sourceVersion = _readSchemaVersion();
    const targetVersion = applicationSchemaVersion;
    if (sourceVersion > targetVersion) {
      throw StateError(
        'Database schema version $sourceVersion is newer than supported $targetVersion.',
      );
    }
    if (sourceVersion != 0 && sourceVersion != targetVersion) {
      throw StateError(
        'Database schema version $sourceVersion is below new-only baseline $targetVersion.',
      );
    }
    _assertCurrentSchemaShape();
    ReadingLibraryStore.createSchema(_db);
    if (sourceVersion == 0) {
      _setSchemaVersion(targetVersion);
    }
  }

  void _assertCurrentSchemaShape() {
    const requiredColumnsByTable = <String, Set<String>>{
      'wordbooks': {
        'id',
        'name',
        'path',
        'word_count',
        'schema_version',
        'metadata_json',
        'created_at',
      },
      'words': {
        'id',
        'wordbook_id',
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
      },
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
      'progress': {
        'id',
        'word_id',
        'times_played',
        'times_correct',
        'last_played',
        'familiarity',
        'ease_factor',
        'interval_days',
        'next_review',
        'consecutive_correct',
        'memory_state',
      },
      'word_memory_events': {
        'id',
        'word_id',
        'event_kind',
        'quality',
        'weak_reasons_json',
        'session_title',
        'created_at',
      },
    };

    for (final entry in requiredColumnsByTable.entries) {
      final rows = _db.select('PRAGMA table_info(${entry.key});');
      final columns = rows
          .map((row) => row['name']?.toString())
          .whereType<String>()
          .toSet();
      final missing = entry.value.difference(columns);
      if (missing.isNotEmpty) {
        throw StateError(
          'Database table ${entry.key} is missing current schema columns: '
          '${missing.join(', ')}.',
        );
      }
    }
  }

  void _setSchemaVersion(int version) {
    _db.execute('PRAGMA user_version = $version;');
  }

  int _readSchemaVersion() {
    final row = _db.select('PRAGMA user_version;');
    if (row.isEmpty) {
      return 0;
    }
    return (row.first['user_version'] as num?)?.toInt() ?? 0;
  }
}

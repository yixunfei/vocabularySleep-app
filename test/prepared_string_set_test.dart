import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/repositories/settings_store_repository.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/settings_string_set_codec.dart';

class _MemoryStore implements SettingsStoreRepository {
  final values = <String, String>{};
  @override
  String? getSetting(String key) => values[key];
  @override
  void setSetting(String key, String value) => values[key] = value;
}

void main() {
  final source = {
    ' z ',
    'z',
    '',
    ' \t',
    '😀',
    '中文',
    'a\nb',
    '"quoted"',
    r'a\b',
    '\u0000',
  };
  final expected = ['\u0000', '"quoted"', 'a\nb', r'a\b', 'z', '中文', '😀'];
  test('prepared JSON freezes trimmed deduplicated sorted Unicode values', () {
    final input = Set<String>.of(source);
    final prepared = PreparedStringSet.fromValues(input);
    input.clear();
    expect(utf8.decode(prepared.utf8Bytes), jsonEncode(expected));
    expect(() => prepared.utf8Bytes[0] = 0, throwsUnsupportedError);
    expect(
      () => prepared.utf8Bytes.buffer.asUint8List()[0] = 0,
      throwsUnsupportedError,
    );
    expect(utf8.decode(PreparedStringSet.fromValues({}).utf8Bytes), '[]');
  });

  test('native prepared bytes persist exact original JSON as SQLite TEXT', () {
    final sql = sqlite3.openInMemory();
    try {
      sql.execute('CREATE TABLE settings(key TEXT PRIMARY KEY,value TEXT)');
      final settings = SettingsService(
        AppDatabaseService.forPracticeWriter(sql, ':memory:'),
      );
      settings.saveStringSet('original', source);
      settings.savePreparedStringSet(
        'prepared',
        PreparedStringSet.fromValues(source),
      );
      final rows = sql.select(
        'SELECT value,typeof(value) AS storage,CAST(value AS BLOB) AS bytes FROM settings ORDER BY key',
      );
      expect(rows[0]['value'], jsonEncode(expected));
      expect(rows[1]['value'], rows[0]['value']);
      expect(rows[1]['storage'], 'text');
      expect(rows[1]['bytes'], rows[0]['bytes']);
      expect(settings.loadStringSet('prepared'), expected.toSet());
      sql.execute(
        "CREATE TRIGGER reject_settings BEFORE INSERT ON settings BEGIN SELECT RAISE(ABORT,'write failed'); END",
      );
      expect(
        () => settings.savePreparedStringSet(
          'prepared',
          PreparedStringSet.fromValues({'new'}),
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(settings.loadStringSet('prepared'), expected.toSet());
    } finally {
      sql.dispose();
    }
  });

  test('custom settings store retains the same TEXT contract', () {
    final store = _MemoryStore();
    final settings = SettingsService.fromRepository(store);
    settings.savePreparedStringSet(
      'prepared',
      PreparedStringSet.fromValues(source),
    );
    expect(store.values['prepared'], jsonEncode(expected));
  });

  test('identical canonical TEXT causes no write or insert trigger', () {
    final sql = sqlite3.openInMemory();
    try {
      sql.execute('CREATE TABLE settings(key TEXT PRIMARY KEY,value TEXT)');
      final settings = SettingsService(
        AppDatabaseService.forPracticeWriter(sql, ':memory:'),
      );
      final prepared = PreparedStringSet.fromValues(source);
      settings.savePreparedStringSet('favorites', prepared);
      final changes = sql.select('SELECT total_changes() AS n').single['n'];
      sql.execute(
        "CREATE TRIGGER reject_settings BEFORE INSERT ON settings BEGIN SELECT RAISE(ABORT,'unexpected write'); END",
      );
      settings.savePreparedStringSet('favorites', prepared);
      expect(sql.select('SELECT total_changes() AS n').single['n'], changes);
      expect(settings.loadStringSet('favorites'), expected.toSet());
      expect(
        () => settings.savePreparedStringSet(
          'favorites',
          PreparedStringSet.fromValues({'changed'}),
        ),
        throwsA(isA<SqliteException>()),
      );
    } finally {
      sql.dispose();
    }
  });

  test('missing, changed, malformed, noncanonical and BLOB values repair', () {
    final sql = sqlite3.openInMemory();
    try {
      sql.execute('CREATE TABLE settings(key TEXT PRIMARY KEY,value TEXT)');
      final settings = SettingsService(
        AppDatabaseService.forPracticeWriter(sql, ':memory:'),
      );
      final prepared = PreparedStringSet.fromValues({'a', 'b'});
      final cases = <Object?>[
        null,
        '["a"]',
        '[broken',
        '["b","a"]',
        '[ "a", "b" ]',
        utf8.encode('["a","b"]'),
      ];
      for (final value in cases) {
        sql.execute('DELETE FROM settings');
        sql.execute('INSERT INTO settings VALUES (?,?)', ['favorites', value]);
        final before =
            sql.select('SELECT total_changes() AS n').single['n'] as int;
        settings.savePreparedStringSet('favorites', prepared);
        expect(
          sql.select('SELECT total_changes() AS n').single['n'],
          before + 1,
        );
        final row = sql
            .select('SELECT value,typeof(value) AS type FROM settings')
            .single;
        expect(row['value'], '["a","b"]');
        expect(row['type'], 'text');
      }
      sql.execute('DELETE FROM settings');
      settings.savePreparedStringSet('favorites', prepared);
      expect(settings.loadStringSet('favorites'), {'a', 'b'});
    } finally {
      sql.dispose();
    }
  });

  test('reused preparation rechecks writes from another connection', () {
    final root = Directory.systemTemp.createTempSync('prepared-recheck-');
    final path = '${root.path}/settings.db';
    final sql = sqlite3.open(path);
    final external = sqlite3.open(path);
    try {
      sql.execute('PRAGMA journal_mode=WAL');
      sql.execute('CREATE TABLE settings(key TEXT PRIMARY KEY,value TEXT)');
      final settings = SettingsService(
        AppDatabaseService.forPracticeWriter(sql, path),
      );
      final prepared = PreparedStringSet.fromValues({'a'});
      settings.savePreparedStringSet('favorites', prepared);
      settings.savePreparedStringSet('favorites', prepared);
      external.execute(
        "UPDATE settings SET value='corrupt' WHERE key='favorites'",
      );
      settings.savePreparedStringSet('favorites', prepared);
      expect(
        external.select('SELECT value FROM settings').single['value'],
        '["a"]',
      );
      expect(sql.select('SELECT total_changes() AS n').single['n'], 2);
    } finally {
      external.dispose();
      sql.dispose();
      root.deleteSync(recursive: true);
    }
  });
}

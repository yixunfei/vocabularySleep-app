import 'dart:convert';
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
}

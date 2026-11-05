import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';

// A different runtime type selects the existing foreground async import path.
class ForegroundImportService extends WordbookImportService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  const source = 'custom:rollback-error';
  String content(List<String> words) => jsonEncode({
    'words': [
      for (final word in words) {'word': word, 'meaning': word},
    ],
  });

  for (final mode in ['sync', 'async', 'background', 'nested']) {
    for (final failure in ['ROLLBACK', 'ABORT']) {
      test('$mode preserves $failure error, original book and retry', () async {
        final temp = await Directory.systemTemp.createTemp('import-rollback-');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (_) async => temp.path);
        AppLogService.instance.resetForTest();
        final database = AppDatabaseService(
          mode == 'background'
              ? WordbookImportService()
              : ForegroundImportService(),
        );
        await database.init();
        final sql = sqlite3.open(database.dbPath);
        addTearDown(() async {
          sql.dispose();
          database.dispose();
          await AppLogService.instance.flushForTest();
          AppLogService.instance.resetForTest();
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
          await temp.delete(recursive: true);
        });
        int syncImport(List<String> words) => database.importWordbookJsonText(
          sourcePath: source,
          name: 'Import error',
          content: content(words),
        );
        Future<int> import(List<String> words) async {
          if (mode == 'sync') return syncImport(words);
          if (mode == 'nested') {
            return database.runPracticeWriterTransaction(
              () => syncImport(words),
            );
          }
          return database.importWordbookJsonTextAsync(
            sourcePath: source,
            name: 'Import error',
            content: content(words),
            yieldEvery: 1,
          );
        }

        syncImport(['original']);
        final book = database.getWordbooks().singleWhere(
          (b) => b.path == source,
        );
        sql.execute('''
          CREATE TRIGGER import_failure BEFORE INSERT ON words
          WHEN NEW.word='boom'
          BEGIN SELECT RAISE($failure, 'original import failure'); END;
        ''');
        await expectLater(
          import(['first', 'boom']),
          throwsA(
            isA<SqliteException>().having(
              (error) => error.message,
              'original error',
              contains('original import failure'),
            ),
          ),
        );
        expect(database.getWords(book.id).map((w) => w.word), ['original']);
        expect(
          database.getWordbooks().singleWhere((b) => b.id == book.id).wordCount,
          1,
        );
        sql.execute('DROP TRIGGER import_failure');
        expect(await import(['first', 'second']), 2);
        expect(database.getWords(book.id).map((w) => w.word), [
          'first',
          'second',
        ]);
        expect(sql.select('PRAGMA integrity_check').single.values.single, 'ok');
      });
    }
  }
}

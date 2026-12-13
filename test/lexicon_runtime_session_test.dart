import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import '../integration_test/support/lexicon_runtime_session.dart';
import 'support/lexicon_package_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('lexicon-runtime-session-');
    await File(
      p.join(root.path, '.practice-process-test'),
    ).writeAsString('test');
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'installs isolated seed and reopens the same application and content',
    () async {
      final fixture = await LexiconPackageFixture.create(
        p.join(root.path, 'seed'),
      );
      final session = await LexiconRuntimeSession.open(
        root.path,
        packagePath: fixture.root.path,
      );
      final book = session.database.getWordbooks().singleWhere(
        (b) => !b.isSpecial,
      );
      final ids = session.database
          .getWordsLite(book.id)
          .map((w) => w.id)
          .toList();
      await session.close();
      final reopened = await LexiconRuntimeSession.open(root.path);
      expect(reopened.database.getWordsLite(book.id).map((w) => w.id), ids);
      expect(
        reopened.database.isolatedConnection
            .select('PRAGMA integrity_check')
            .single
            .values
            .single,
        'ok',
      );
      await reopened.close();
      await expectLater(
        LexiconRuntimeSession.open(root.path, packagePath: fixture.root.path),
        throwsStateError,
      );
    },
  );

  test('unmarked root is rejected before support creation', () async {
    await File(p.join(root.path, '.practice-process-test')).delete();
    await expectLater(LexiconRuntimeSession.open(root.path), throwsStateError);
    expect(await Directory(p.join(root.path, 'support')).exists(), isFalse);
  });

  test('unmarked existing database is not migrated or overwritten', () async {
    await Directory(p.join(root.path, 'support')).create();
    final path = p.join(root.path, 'support', 'vocabulary.db');
    final db = sqlite3.open(path);
    db.execute('CREATE TABLE sentinel(value TEXT)');
    db.execute("INSERT INTO sentinel VALUES ('preserve')");
    db.dispose();
    final before = await File(path).readAsBytes();
    await expectLater(LexiconRuntimeSession.open(root.path), throwsStateError);
    expect(await File(path).readAsBytes(), before);
  });

  test(
    'external directory link is rejected before creating a database',
    () async {
      final outside = await Directory.systemTemp.createTemp('lexicon-outside-');
      final link = Link(p.join(root.path, 'support'));
      try {
        await File(p.join(outside.path, 'sentinel')).writeAsString('preserve');
        if (Platform.isWindows) {
          String quote(String value) => "'${value.replaceAll("'", "''")}'";
          final result = await Process.run('powershell.exe', [
            '-NoProfile',
            '-Command',
            "\$ErrorActionPreference='Stop'; New-Item -ItemType Junction -Path ${quote(link.path)} -Target ${quote(outside.path)} | Out-Null",
          ]);
          expect(result.exitCode, 0, reason: '${result.stderr}');
        } else {
          await link.create(outside.path);
        }
        await expectLater(
          LexiconRuntimeSession.open(root.path),
          throwsStateError,
        );
        expect(
          await File(p.join(outside.path, 'vocabulary.db')).exists(),
          isFalse,
        );
        expect(
          await File(p.join(outside.path, 'sentinel')).readAsString(),
          'preserve',
        );
      } finally {
        // Remove the link itself before recursive temporary-directory cleanup.
        if (await link.exists()) await link.delete();
        await outside.delete(recursive: true);
      }
    },
  );
}

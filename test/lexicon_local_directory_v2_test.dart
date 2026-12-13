import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/models/lexicon_package_manifest_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_local_directory_v2.dart';

import 'support/lexicon_package_fixture.dart';

void main() {
  late Directory root;
  late File metadata;
  late Map<String, Object?> book;
  late String packageId;

  Future<String> writeBooks(List<Map<String, Object?>> books) async {
    final bytes = utf8.encode(
      jsonEncode({
        'format': 'wordbook.local-directory-fixture.v1',
        'governanceSha256': LexiconPackageFixture.revision,
        'releaseAllowed': false,
        'books': books,
      }),
    );
    await metadata.writeAsBytes(bytes);
    return sha256.convert(bytes).toString();
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lxd-');
    metadata = File(p.join(root.path, 'catalog.json'));
    final source = p.join(root.path, 'p1');
    await LexiconPackageFixture.create(source);
    packageId = (await LexiconPackageManifestV2.read(source)).packageId;
    book = {
      'bookId': LexiconPackageFixture.bookId,
      'name': 'Example',
      'category': ['A'],
      'path': 'A/Example.json',
      'entries': 1,
      'items': 1,
      'structureComplete': true,
      'sourceLanguage': 'en',
      'glossLanguage': 'zh',
      'sourceSha256': LexiconPackageFixture.revision,
      'stageManifestSha256': LexiconPackageFixture.revision,
      'releaseAllowed': false,
      'package': 'p1',
      'packageSha256': packageId,
      'packageBytes': 1,
    };
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('digest and path failures cannot open an unpinned directory', () async {
    final digest = await writeBooks([book]);
    expect(digest, isNot(LexiconPackageFixture.revision));
    await expectLater(
      LexiconLocalDirectoryV2.open(
        metadata.path,
        expectedSha256: LexiconPackageFixture.revision,
      ),
      throwsFormatException,
    );
    final external = await writeBooks([
      {...book, 'package': '../p1'},
    ]);
    await expectLater(
      LexiconLocalDirectoryV2.open(metadata.path, expectedSha256: external),
      throwsFormatException,
    );
    final duplicate = await writeBooks([book, book]);
    await expectLater(
      LexiconLocalDirectoryV2.open(metadata.path, expectedSha256: duplicate),
      throwsFormatException,
    );
  });

  test(
    'directory resolves selected package identity before activation',
    () async {
      final digest = await writeBooks([book]);
      final directory = await LexiconLocalDirectoryV2.open(
        metadata.path,
        expectedSha256: digest,
      );
      expect(directory.filter(query: 'EXAM', category: 'A'), hasLength(1));
      final selected = await directory.resolvePackage(book['bookId'] as String);
      expect(selected.packageId, packageId);
      final app = await AppDatabaseService.createIsolated(
        p.join(root.path, 'app.sqlite'),
      );
      final content = p.join(root.path, 'content');
      final catalog = await LexiconApplicationCatalogV2.open(app, content);
      try {
        await expectLater(
          catalog.installNewBook(
            selected.path,
            name: selected.book.name,
            glossLanguage: selected.book.glossLanguage,
            expectedPackageId: LexiconPackageFixture.revision,
          ),
          throwsFormatException,
        );
        expect(catalog.installedBookIds(), isEmpty);
        expect(Directory(p.join(content, '.pending')).listSync(), isEmpty);
        await catalog.installNewBook(
          selected.path,
          name: selected.book.name,
          glossLanguage: selected.book.glossLanguage,
          expectedPackageId: selected.packageId,
        );
        expect(catalog.installedBookIds(), {selected.book.id});
      } finally {
        await catalog.close();
        app.dispose();
      }
    },
  );
}

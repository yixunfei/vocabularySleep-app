import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/models/lexicon_package_manifest_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';

import 'lexicon_real50k_metrics.dart';
import 'lexicon_runtime_session.dart';

class LocalCapacityFixture {
  LocalCapacityFixture._(this.root, this.sha256, this.rows);

  final String root;
  final String sha256;
  final List<Map<String, dynamic>> rows;
  static const reviewedEnglish = 'en_zh_15000_wordbook';
  static const reviewedGreek = '中文-希腊语_12000';
  Iterable<Map<String, dynamic>> get supported =>
      rows.where((row) => row.containsKey('package'));
  Iterable<String> get held => rows
      .where((row) => !row.containsKey('package'))
      .map((row) => row['name'] as String);
  int get wordCount =>
      supported.fold(0, (total, row) => total + (row['items'] as int));

  static Future<LocalCapacityFixture> open(String path, String expected) async {
    expect(p.isAbsolute(path), isTrue);
    final file = File(await File(path).resolveSymbolicLinks());
    final bytes = await file.readAsBytes();
    final digest = crypto.sha256.convert(bytes).toString();
    expect(digest, expected);
    final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    expect(json['format'], 'wordbook.local-capacity.v1');
    expect(json['releaseAllowed'], isFalse);
    final rows = (json['books'] as List).cast<Map<String, dynamic>>();
    final fixture = LocalCapacityFixture._(p.dirname(file.path), digest, rows);
    expect(rows.map((row) => row['bookId']).toSet(), hasLength(32));
    expect(rows.map((row) => row['name']).toSet(), hasLength(32));
    expect(rows, hasLength(32));
    expect(
      rows.map((row) => row['name']),
      containsAll([reviewedEnglish, reviewedGreek]),
    );
    expect(
      fixture.held,
      anyOf(isEmpty, unorderedEquals([reviewedEnglish, reviewedGreek])),
    );
    for (final row in fixture.supported) {
      final count = row['name'] == reviewedEnglish ? 15000 : 12000;
      expect(row['items'], count);
      expect(row['entries'], count);
    }
    return fixture;
  }

  Future<void> install(
    AppDatabaseService database,
    LexiconRuntimeSession? runtime,
    LexiconReal50kMetrics metrics,
    File progress,
  ) async {
    for (final row in supported) {
      final name = row['name'] as String;
      final bookId = row['bookId'] as String;
      final source = await _resolveSource(row, runtime != null);
      await metrics.measure('install:$bookId', () async {
        if (runtime != null) {
          await runtime.catalog.installNewBook(
            source,
            name: name,
            glossLanguage: row['glossLanguage'] as String,
          );
        } else {
          final count = await database.importWordbookFileAsync(
            filePath: source,
            name: name,
          );
          expect(count, row['items'], reason: name);
        }
      });
      await progress.writeAsString(
        '${jsonEncode({'bookId': bookId, 'elapsedMicros': metrics.elapsed['install:$bookId']})}\n',
        mode: FileMode.append,
        flush: true,
      );
    }
  }

  Future<String> _resolveSource(
    Map<String, dynamic> row,
    bool canonical,
  ) async {
    final declared = p.join(
      root,
      row[canonical ? 'package' : 'source'] as String,
    );
    final resolved = canonical
        ? await Directory(declared).resolveSymbolicLinks()
        : await File(declared).resolveSymbolicLinks();
    expect(p.isWithin(root, resolved), isTrue);
    if (canonical) {
      final manifest = await LexiconPackageManifestV2.read(resolved);
      expect(manifest.packageId, row['packageSha256']);
      expect(manifest.bookId, row['bookId']);
      expect(manifest.data['source']['sha256'], row['sourceSha256']);
      expect(manifest.data['items'], row['items']);
    } else {
      final digest = await crypto.sha256.bind(File(resolved).openRead()).first;
      expect(digest.toString(), row['sourceSha256']);
    }
    return resolved;
  }
}

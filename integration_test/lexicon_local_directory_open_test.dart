import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_content_worker_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_local_directory_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_package_installer_v2.dart';

import 'support/practice_process_sandbox.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'native workers open every package in the pinned 967-book directory',
    (_) async {
      final sandbox = PracticeProcessSandbox.open();
      final fixture =
          Platform.environment['LEXICON_DIRECTORY_FIXTURE'] ??
          const String.fromEnvironment('LEXICON_DIRECTORY_FIXTURE');
      final fixtureSha =
          Platform.environment['LEXICON_DIRECTORY_FIXTURE_SHA256'] ??
          const String.fromEnvironment('LEXICON_DIRECTORY_FIXTURE_SHA256');
      expect(p.isAbsolute(fixture), isTrue);
      expect(fixtureSha, matches(RegExp(r'^[a-f0-9]{64}$')));
      final timer = Stopwatch()..start();
      final directory = await LexiconLocalDirectoryV2.open(
        fixture,
        expectedSha256: fixtureSha,
      );
      final metadataMicros = timer.elapsedMicroseconds;
      final books = directory.filter(availableOnly: true);
      expect(directory.filter(), hasLength(967));
      expect(books, hasLength(967));
      expect(directory.categories, hasLength(19));
      final output = File(p.join(sandbox.root.path, 'directory-opens.jsonl'));
      final report = File(p.join(sandbox.root.path, 'directory-opens.json'));
      expect(await report.exists(), isFalse);
      expect(await output.exists(), isFalse);
      final records = output.openWrite();
      try {
        for (var i = 0; i < books.length; i++) {
          final book = books[i];
          final sample = await _readBook(directory, book);
          records.writeln(jsonEncode(sample));
          if ((i + 1) % 100 == 0) {
            await records.flush();
            debugPrint('Opened ${i + 1}/${books.length} directory packages');
          }
        }
      } finally {
        await records.close();
      }
      expect(await File(sandbox.databasePath).exists(), isFalse);
      await report.writeAsString(
        jsonEncode({
          'platform': Platform.operatingSystem,
          'buildMode': kProfileMode ? 'profile' : 'debug',
          'catalogSha256': fixtureSha,
          'pid': pid,
          'booksOpened': books.length,
          'categories': directory.categories.length,
          'metadataMicros': metadataMicros,
          'catalogToLastCloseMicros': timer.elapsedMicroseconds,
        }),
        flush: true,
      );
    },
    timeout: const Timeout(Duration(minutes: 24)),
  );
}

Future<Map<String, Object?>> _readBook(
  LexiconLocalDirectoryV2 directory,
  LexiconDirectoryBookV2 book,
) async {
  final timer = Stopwatch()..start();
  final selected = await directory.resolvePackage(book.id);
  final worker = await LexiconContentWorkerV2.open(
    LexiconContentSelectionV2(
      bookId: book.id,
      packageId: selected.packageId,
      generation: 1,
      directory: selected.path,
    ),
  );
  try {
    expect(worker.itemCount, book.itemCount);
    final firstItem = (await worker.page(limit: 1)).single;
    final first = await _readDetail(worker, firstItem);
    final firstOpenMicros = timer.elapsedMicroseconds;
    timer.reset();
    final repeated = await _readDetail(worker, firstItem);
    final repeatDetailMicros = timer.elapsedMicroseconds;
    expect(repeated, first);
    final identity = StringBuffer();
    var count = 0;
    var ordinal = 0;
    var lastItem = firstItem;
    void add(LexiconItemSummaryV2 item) {
      if (item.ordinal <= ordinal) throw StateError('Unordered directory item');
      ordinal = item.ordinal;
      count++;
      lastItem = item;
      identity.writeln(
        '${item.ordinal}\t${item.itemId}\t${item.entryId}\t${item.revision}',
      );
    }

    // Source ordinals may skip header rows and gaps in the original sheet.
    add(firstItem);
    while (count < book.itemCount) {
      final page = await worker.page(afterOrdinal: ordinal);
      if (page.isEmpty) throw StateError('Incomplete directory pagination');
      page.forEach(add);
    }
    expect(count, book.itemCount);
    final last = await _readDetail(worker, lastItem);
    return {
      'bookId': book.id,
      'packageId': selected.packageId,
      'items': book.itemCount,
      'firstOpenMicros': firstOpenMicros,
      'repeatDetailMicros': repeatDetailMicros,
      'itemOrderSha256': sha256
          .convert(utf8.encode(identity.toString()))
          .toString(),
      'first': first,
      'last': last,
    };
  } finally {
    await worker.close();
  }
}

Future<Map<String, Object?>> _readDetail(
  LexiconContentWorkerV2 worker,
  LexiconItemSummaryV2 item,
) async {
  final detail = (await worker.detail(item.entryId, revision: item.revision))!;
  expect(detail.entryId, item.entryId);
  expect(detail.revision, item.revision);
  expect(detail.lemma, item.lemma);
  expect(detail.language, item.language);
  return {
    'ordinal': item.ordinal,
    'itemId': item.itemId,
    'detail': detail.data,
  };
}

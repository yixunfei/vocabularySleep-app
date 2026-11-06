import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/models/wordbook_page_cursor.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';

void main() {
  final path = Platform.environment['REAL_50K_DATABASE'];
  test('real50k native cursor traversal and deep page profile', () async {
    final source = File(path!);
    final beforeHash = (await sha256.bind(source.openRead()).first).toString();
    final sql = sqlite3.open(path, mode: OpenMode.readOnly);
    addTearDown(sql.dispose);
    // Existing-connection adapter avoids initialization/migration of evidence.
    final service = AppDatabaseService.forPracticeWriter(sql, path);
    final books = sql.select('SELECT DISTINCT wordbook_id FROM words');
    expect(books, hasLength(1));
    final bookId = books.single['wordbook_id'] as int;
    final reference = sql
        .select(
          'SELECT id FROM words WHERE wordbook_id=? ORDER BY sort_index,id',
          [bookId],
        )
        .map((row) => row['id'] as int)
        .toList();
    expect(reference, hasLength(50000));
    expect(reference.toSet(), hasLength(50000));
    WordbookPageCursor cursor(WordEntry word, bool before) =>
        WordbookPageCursor(
          wordbookId: bookId,
          sortIndex: word.sortIndex!,
          wordId: word.id!,
          before: before,
        );

    var page = service.getWordsLite(bookId, limit: 60);
    var lastPage = page;
    final forward = <int>[];
    var forwardPages = 0;
    while (page.isNotEmpty && forwardPages < 1000) {
      expect(page.length, lessThanOrEqualTo(60));
      forward.addAll(page.map((word) => word.id!));
      forwardPages++;
      lastPage = page;
      page = service.getWordsLiteAtCursor(cursor(page.last, false));
    }
    expect(forward, reference);
    final reverse = <int>[];
    page = lastPage;
    var reversePages = 0;
    while (page.isNotEmpty && reversePages < 1000) {
      reverse.addAll(page.reversed.map((word) => word.id!));
      reversePages++;
      page = service.getWordsLiteAtCursor(cursor(page.first, true));
    }
    expect(reverse, reference.reversed);
    final profiles = <Map<String, Object?>>[];
    for (final offset in [60, 24000, 48000]) {
      final boundary = service
          .getWordsLite(bookId, limit: 1, offset: offset - 1)
          .single;
      for (final useCursor in [false, true]) {
        final samples = <int>[];
        for (var iteration = 0; iteration < 30; iteration++) {
          final watch = Stopwatch()..start();
          final result = useCursor
              ? service.getWordsLiteAtCursor(cursor(boundary, false))
              : service.getWordsLite(bookId, limit: 60, offset: offset);
          watch.stop();
          expect(
            result.map((word) => word.id),
            reference.skip(offset).take(60),
          );
          if (iteration >= 5) samples.add(watch.elapsedMicroseconds);
        }
        final sorted = [...samples]..sort();
        profiles.add({
          'offset': offset,
          'cursor': useCursor,
          'samplesMicros': samples,
          'p95Micros': sorted[23],
        });
      }
    }
    var anchorWindows = 0;
    for (var offset = 0; offset < reference.length; offset += 60) {
      final remaining = reference.length - offset;
      final before = remaining > 29 ? 29 : remaining - 1;
      final anchored = service.getWordsLiteAroundId(
        bookId,
        wordId: reference[offset + before],
        beforeCount: before,
        limit: 60,
      );
      expect(anchored, isNotNull);
      expect(
        anchored!.map((w) => w.toJsonMap()).toList(),
        service
            .getWordsLite(bookId, limit: 60, offset: offset)
            .map((w) => w.toJsonMap())
            .toList(),
      );
      anchorWindows++;
    }
    final anchorProfiles = <Map<String, Object?>>[];
    for (final offset in [0, 24000, 48000]) {
      for (final anchored in [false, true]) {
        final samples = <int>[];
        for (var i = 0; i < 30; i++) {
          final watch = Stopwatch()..start();
          final rows = anchored
              ? service.getWordsLiteAroundId(
                  bookId,
                  wordId: reference[offset + 29],
                  beforeCount: 29,
                  limit: 60,
                )!
              : service.getWordsLite(bookId, limit: 60, offset: offset);
          watch.stop();
          expect(rows.map((w) => w.id), reference.skip(offset).take(60));
          if (i >= 5) samples.add(watch.elapsedMicroseconds);
        }
        final sorted = [...samples]..sort();
        anchorProfiles.add({
          'offset': offset,
          'anchored': anchored,
          'samplesMicros': samples,
          'p95Micros': sorted[23],
        });
      }
    }
    expect(sql.select('PRAGMA integrity_check').single.values.single, 'ok');
    expect((await sha256.bind(source.openRead()).first).toString(), beforeHash);
    final report = Platform.environment['CURSOR_PROFILE_REPORT'];
    if (report != null) {
      File(report).writeAsStringSync(
        jsonEncode({
          'sourceDatabase': path,
          'databaseSha256': beforeHash,
          'rows': reference.length,
          'forwardPages': forwardPages,
          'reversePages': reversePages,
          'completeOrderVerified': true,
          'sourceUnchanged': true,
          'sqliteVersion': sqlite3.version.toString(),
          'profiles': profiles,
          'anchorWindows': anchorWindows,
          'anchorProfiles': anchorProfiles,
          'limitations':
              'Flutter test native SQLite service, not rendered UI or device timing; warm samples include row decoding.',
        }),
      );
    }
  }, skip: path == null);
}

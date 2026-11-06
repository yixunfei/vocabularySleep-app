import 'package:vocabulary_sleep_app/src/services/database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'test_support/practice_recovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PracticeRecoveryHarness h;
  setUp(() async {
    h = PracticeRecoveryHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());

  test(
    'startup restores all favorite and task identities beyond 100 rows',
    () async {
      final expected = <String, Set<String>>{};
      for (final path in ['builtin:favorites', 'builtin:task']) {
        final book = h.database.getWordbooks().singleWhere(
          (b) => b.path == path,
        );
        // Two exact pages plus a tail; raw-only identity must use full entries.
        for (var i = 0; i < 203; i++) {
          h.database.upsertWord(
            book.id,
            WordEntryPayload(
              word: 'item $i',
              rawContent: 'raw identity $i',
              fields: const [],
              primaryGloss: i == 202 ? '' : 'meaning $i',
            ),
          );
        }
        expected[path] = h.database
            .getWords(book.id, limit: -1)
            .map((w) => w.collectionReferenceKey)
            .toSet();
        expect(expected[path], hasLength(203));
      }
      await h.state.init();
      expect(h.state.favorites, expected['builtin:favorites']);
      expect(h.state.taskWords, expected['builtin:task']);
      // A later special-book refresh must not truncate the other collection.
      await h.state.clearTaskWordbook();
      expect(h.state.taskWords, isEmpty);
      expect(h.state.favorites, expected['builtin:favorites']);
    },
  );
}

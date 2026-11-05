import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';

void main() {
  final service = WordbookImportService();
  const formats = {
    'list': '[{"word":"first"},{"word":"second"}]',
    'container': '{"words":[{"word":"first"},{"word":"second"}]}',
    'single': '{"word":"first"}',
    'jsonl': '{"word":"first"}\n{"word":"second"}',
  };
  for (final format in formats.entries) {
    for (final error in [
      StateError('consumer failed'),
      const FormatException('consumer failed'),
    ]) {
      for (final progress in [false, true]) {
        test(
          '${format.key} propagates ${error.runtimeType} from ${progress ? 'progress' : 'payload'}',
          () {
            var calls = 0;
            void fail() {
              calls++;
              throw error;
            }

            expect(
              () => service.processJsonText(
                format.value,
                onPayload: (_) {
                  if (!progress) fail();
                },
                onProgress: (_, _) {
                  if (progress) fail();
                },
              ),
              throwsA(same(error)),
            );
            expect(
              calls,
              1,
              reason: 'A callback failure must not retry parsing',
            );
          },
        );
      }
    }
  }
  test('JSONL still skips malformed rows and processes valid rows once', () {
    final words = <String>[];
    final count = service.processJsonText(
      '{"word":"first"}\n{bad}\n{"word":"second"}',
      onPayload: (payload) => words.add(payload.word),
    );
    expect(count, 2);
    expect(words, ['first', 'second']);
  });
}

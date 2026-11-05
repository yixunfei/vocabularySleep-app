import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_limits.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';

void main() {
  test('definition count and byte bounds remain independent', () {
    final context = PracticeRecoveryContext(
      sessionId: 'bounds',
      title: 'Bounds',
      words: const [WordEntry(id: 1, wordbookId: 1, word: 'a')],
    );
    final data = jsonDecode(context.definition) as Map<String, dynamic>;
    final one = (data['queue'] as List).single;
    data['queue'] = List.filled(maxPracticeSessionWords, one);
    final accepted = jsonEncode(data);
    expect(
      (PracticeRecoveryContext.validateDefinition(accepted)['queue'] as List),
      hasLength(50000),
    );
    data['queue'] = List.filled(maxPracticeSessionWords + 1, one);
    expect(
      () => PracticeRecoveryContext.validateDefinition(jsonEncode(data)),
      throwsFormatException,
    );
    final padded = accepted.padRight(maxPracticeRecoveryDefinitionBytes, ' ');
    expect(
      (PracticeRecoveryContext.validateDefinition(padded)['queue'] as List),
      hasLength(50000),
    );
    expect(
      () => PracticeRecoveryContext.validateDefinition('$padded '),
      throwsFormatException,
    );
    // Byte budget, not code-unit budget: non-ASCII data cannot bypass it.
    final unicode = '汉' * (maxPracticeRecoveryDefinitionBytes ~/ 3 + 1);
    expect(
      () => PracticeRecoveryContext.validateDefinition(unicode),
      throwsFormatException,
    );
  });
}

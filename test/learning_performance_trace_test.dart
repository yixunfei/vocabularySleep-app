import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/services/learning/learning_performance_trace.dart';

void main() {
  test('sync tracing preserves result identity and executes once', () {
    final value = Object();
    var calls = 0;
    expect(
      identical(
        LearningPerformanceTrace.sync('test', () {
          calls++;
          return value;
        }),
        value,
      ),
      isTrue,
    );
    expect(calls, 1);
  });
  test('sync tracing preserves original failure', () {
    final error = StateError('injected');
    expect(
      () => LearningPerformanceTrace.sync('test', () => throw error),
      throwsA(same(error)),
    );
  });
  test('async tracing preserves result and runs once', () async {
    final value = Object();
    var calls = 0;
    expect(
      await LearningPerformanceTrace.async('test', () async {
        calls++;
        return value;
      }),
      same(value),
    );
    expect(calls, 1);
  });
  test('async tracing preserves original failure', () async {
    final error = StateError('injected');
    await expectLater(
      LearningPerformanceTrace.async('test', () => Future<Object>.error(error)),
      throwsA(same(error)),
    );
  });
}

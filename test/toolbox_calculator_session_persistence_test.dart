import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/services/calculator/toolbox_calculator_session_persistence.dart';
import 'package:vocabulary_sleep_app/src/services/calculator/toolbox_calculator_session_snapshot.dart';
import 'package:vocabulary_sleep_app/src/services/calculator/toolbox_calculator_session_store.dart';

class _Store implements ToolboxCalculatorSessionStore {
  bool failSynchronously = true;
  final saved = <ToolboxCalculatorSessionSnapshot>[];

  @override
  Future<ToolboxCalculatorSessionSnapshot?> load() async => null;

  @override
  Future<void> save(ToolboxCalculatorSessionSnapshot snapshot) {
    if (failSynchronously) throw StateError('storage unavailable');
    saved.add(snapshot);
    return Future<void>.value();
  }
}

void main() {
  test('saving recovers after a synchronous storage failure', () async {
    final store = _Store();
    final persistence = ToolboxCalculatorSessionPersistence(store);
    persistence.schedule(
      const ToolboxCalculatorSessionSnapshot(answerExpression: '1'),
    );
    await Future<void>.delayed(Duration.zero);
    store.failSynchronously = false;
    const latest = ToolboxCalculatorSessionSnapshot(answerExpression: '2');
    persistence.schedule(latest);
    await Future<void>.delayed(Duration.zero);
    expect(store.saved, [latest]);
    await persistence.flush(latest);
  });
}

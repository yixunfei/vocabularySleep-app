import 'dart:async';

/// Coalesces rapid control changes. Capture the current snapshot before
/// disposal, then write in order even if a previous write is still pending.
class ToolboxPreferenceWriter<T> {
  ToolboxPreferenceWriter(this._save, {required this.delay});

  final Future<void> Function(T) _save;
  final Duration delay;
  Timer? _timer;
  Future<void> _tail = Future<void>.value();
  T Function()? _snapshot;

  void schedule(T Function() snapshot) {
    _timer?.cancel();
    _snapshot = snapshot;
    _timer = Timer(delay, flush);
  }

  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    final snapshot = _snapshot;
    _snapshot = null;
    if (snapshot != null) {
      final value = snapshot();
      _tail = _tail.then((_) => _save(value));
    }
    return _tail;
  }
}

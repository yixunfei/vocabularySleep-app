import 'dart:async';
import 'package:flutter/foundation.dart';
import 'learning_today_plan.dart';

typedef LearningTodayPlanReader = Future<LearningTodayPlan?> Function();

/// At most one active read; invalidations during it merge into one next read.
class LearningTodayPlanLoader extends ChangeNotifier {
  LearningTodayPlanLoader(this.read);
  final LearningTodayPlanReader read;
  LearningTodayPlan? plan;
  bool failed = false;
  bool changed = false;
  bool _visible = false;
  bool _disposed = false;
  bool _running = false;
  bool _dirty = false;
  int _generation = 0;
  Timer? _scheduled;
  Timer? _retry;

  bool get busy => _running || _dirty;

  void setVisible(bool value) {
    if (_visible == value) return;
    _visible = value;
    refresh();
  }

  void refresh() {
    if (_disposed) return;
    _generation++;
    _dirty = true;
    plan = null;
    failed = false;
    _retry?.cancel();
    _scheduled?.cancel();
    _scheduled = null;
    notifyListeners();
    _schedule();
  }

  bool _current(int generation) =>
      !_disposed && _visible && generation == _generation;

  void _schedule() {
    if (_disposed || !_visible || _running || !_dirty || _scheduled != null) {
      return;
    }
    // Capture/copy starts outside the widget build. Heavy native work is in
    // AppState's isolate, not merely postponed synchronous scheduling.
    _scheduled = Timer(Duration.zero, () {
      _scheduled = null;
      unawaited(_load());
    });
  }

  Future<void> _load() async {
    if (_disposed || !_visible || _running || !_dirty) return;
    _running = true;
    _dirty = false;
    final generation = _generation;
    try {
      final result = await read();
      if (_current(generation)) {
        plan = result;
        failed = false;
        if (result == null) _retryUnavailable();
      }
    } catch (_) {
      if (_current(generation)) {
        plan = null;
        failed = true;
      }
    } finally {
      _finish();
    }
  }

  void _retryUnavailable() {
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 1), refresh);
  }

  Future<void> start(ValueChanged<LearningTodayPlan> onStart) async {
    final shown = plan;
    if (_disposed ||
        !_visible ||
        busy ||
        failed ||
        shown == null ||
        shown.queue.isEmpty) {
      return;
    }
    _running = true;
    final generation = ++_generation;
    notifyListeners();
    LearningTodayPlan? launch;
    try {
      final current = await read();
      if (!_current(generation)) return;
      plan = current;
      if (current == null || !_sameLaunch(shown, current)) {
        changed = true;
        if (current == null) _retryUnavailable();
        return;
      }
      changed = false;
      launch = shown;
    } catch (_) {
      if (_current(generation)) {
        plan = null;
        failed = true;
      }
    } finally {
      _finish();
    }
    if (launch != null && _current(generation)) onStart(launch);
  }

  void _finish() {
    _running = false;
    if (_disposed) return;
    notifyListeners();
    _schedule();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _scheduled?.cancel();
    _retry?.cancel();
    super.dispose();
  }
}

bool _sameLaunch(LearningTodayPlan shown, LearningTodayPlan current) =>
    current.wordbookId == shown.wordbookId &&
    current.revision == shown.revision &&
    current.generatedAt.year == shown.generatedAt.year &&
    current.generatedAt.month == shown.generatedAt.month &&
    current.generatedAt.day == shown.generatedAt.day &&
    listEquals(
      current.queue.map((w) => w.id).toList(),
      shown.queue.map((w) => w.id).toList(),
    );

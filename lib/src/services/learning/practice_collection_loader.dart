import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../models/practice_collection_entries.dart';

class PracticeCollectionLoader extends ChangeNotifier {
  PracticeCollectionLoader(this.read);
  final Future<PracticeCollectionEntries?> Function() read;
  PracticeCollectionEntries? value;
  bool failed = false;
  bool _visible = false, _disposed = false, _running = false, _dirty = false;
  int _generation = 0;
  Timer? _scheduled, _retry;

  void setVisible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    refresh();
  }

  void refresh() {
    if (_disposed) return;
    _generation++;
    _dirty = true;
    value = null;
    failed = false;
    _scheduled?.cancel();
    _scheduled = null;
    _retry?.cancel();
    notifyListeners();
    _schedule();
  }

  void check() {
    if (value != null && !value!.isCurrent()) refresh();
  }

  void _schedule() {
    if (_disposed || !_visible || _running || !_dirty || _scheduled != null) {
      return;
    }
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
    bool current() => !_disposed && _visible && generation == _generation;
    try {
      final result = await read();
      if (current()) {
        value = result != null && result.isCurrent() ? result : null;
        failed = false;
        if (value == null) _retry = Timer(const Duration(seconds: 1), refresh);
      }
    } catch (_) {
      if (current()) failed = true;
    } finally {
      _running = false;
      if (!_disposed) {
        notifyListeners();
        _schedule();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _scheduled?.cancel();
    _retry?.cancel();
    super.dispose();
  }
}

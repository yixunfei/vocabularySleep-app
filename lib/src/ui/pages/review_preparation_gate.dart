import 'dart:async';
import 'package:flutter/material.dart';
import '../../i18n/app_i18n.dart';
import 'review_session_preparation.dart';

typedef ReviewPrepare =
    Future<ReviewPreparation?> Function(bool Function() current);

/// Serial preparation with revision (widget update) and visibility invalidation.
class ReviewPreparationGate extends StatefulWidget {
  const ReviewPreparationGate({
    super.key,
    required this.prepare,
    required this.builder,
    required this.title,
    required this.i18n,
  });
  final ReviewPrepare prepare;
  final Widget Function(BuildContext, ReviewPreparation) builder;
  final String title;
  final AppI18n i18n;
  @override
  State<ReviewPreparationGate> createState() => _GateState();
}

class _GateState extends State<ReviewPreparationGate>
    with WidgetsBindingObserver {
  bool _visible = false, _active = true, _running = false, _dirty = true;
  bool _failed = false;
  int _generation = 0;
  Timer? _timer;
  ReviewPreparation? _value;
  Widget? _retained;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _active =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (_visible != visible) {
      _visible = visible;
      _refresh();
    }
  }

  @override
  void didUpdateWidget(ReviewPreparationGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    setState(_refresh);
  }

  void _refresh() {
    _generation++;
    _dirty = true;
    _value = null;
    _failed = false;
    _timer?.cancel();
    _timer = null;
    _schedule();
  }

  void _schedule() {
    if (!mounted ||
        !_visible ||
        !_active ||
        _running ||
        !_dirty ||
        _timer != null) {
      return;
    }
    _timer = Timer(Duration.zero, () {
      _timer = null;
      unawaited(_load());
    });
  }

  Future<void> _load() async {
    if (!mounted || !_visible || !_active || _running || !_dirty) return;
    _running = true;
    _dirty = false;
    final generation = _generation;
    bool current() =>
        mounted && _visible && _active && generation == _generation;
    try {
      final value = await widget.prepare(current);
      if (current()) {
        _value = value;
        // A null result from a current request is not a ready empty queue.
        _failed = value == null;
        if (value != null) _retained = null;
      }
    } catch (_) {
      if (current()) _failed = true;
    } finally {
      _running = false;
      if (mounted) {
        setState(() {});
        _schedule();
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = _value;
    if (value != null) _retained ??= widget.builder(context, value);
    final loading = value == null;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: loading,
          child: TickerMode(
            enabled: !loading,
            child: KeyedSubtree(
              key: const ValueKey('review-preparation-ready'),
              child: _retained ?? const SizedBox.shrink(),
            ),
          ),
        ),
        if (loading)
          Scaffold(
            appBar: AppBar(title: Text(widget.title)),
            body: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!_failed) const CircularProgressIndicator(),
                    const SizedBox(height: 12),
                    Text(
                      widget.i18n.t(
                        _failed
                            ? 'practice.collections.load_failed'
                            : 'processing',
                      ),
                      key: ValueKey(
                        _failed
                            ? 'review-preparation-error'
                            : 'review-preparation-loading',
                      ),
                    ),
                    if (_failed) ...[
                      const SizedBox(height: 12),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: () => setState(_refresh),
                        child: Text(widget.i18n.t('practice.recovery.retry')),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

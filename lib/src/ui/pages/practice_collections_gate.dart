import 'package:flutter/material.dart';
import '../../i18n/app_i18n.dart';
import '../../models/practice_collection_entries.dart';
import '../../services/learning/practice_collection_loader.dart';
import '../../state/app_state.dart';
import '../widgets/study_search_loading_view.dart';

class PracticeCollectionsScope extends InheritedWidget {
  const PracticeCollectionsScope({
    super.key,
    required this.entries,
    required this.run,
    required this.canLaunch,
    required super.child,
  });
  final PracticeCollectionEntries entries;
  final Future<void> Function(Future<void> Function()) run;
  final bool Function() canLaunch;
  static PracticeCollectionsScope? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PracticeCollectionsScope>();
  @override
  bool updateShouldNotify(PracticeCollectionsScope oldWidget) =>
      !identical(entries, oldWidget.entries);
}

class PracticeCollectionsGate extends StatefulWidget {
  const PracticeCollectionsGate({
    super.key,
    required this.state,
    required this.builder,
  });
  final AppState state;
  final Widget Function(BuildContext, PracticeCollectionEntries) builder;
  @override
  State<PracticeCollectionsGate> createState() => _GateState();
}

class _GateState extends State<PracticeCollectionsGate>
    with WidgetsBindingObserver {
  late final PracticeCollectionLoader _loader;
  PracticeCollectionEntries? _shown;
  bool _ticker = false,
      _active = true,
      _launching = false,
      _launchFailed = false;
  @override
  void initState() {
    super.initState();
    _loader = PracticeCollectionLoader(
      () => widget.state.practiceCollectionsAsync(),
    )..addListener(_changed);
    widget.state.addListener(_check);
    WidgetsBinding.instance.addObserver(this);
    _active =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _check() => _loader.check();
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ticker = TickerMode.valuesOf(context).enabled;
    _loader.setVisible(_ticker && _active);
  }

  @override
  void didUpdateWidget(PracticeCollectionsGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.state, widget.state)) {
      oldWidget.state.removeListener(_check);
      widget.state.addListener(_check);
      _loader.refresh();
    } else {
      if (_loader.value == null && !_loader.failed) {
        _loader.refresh();
      } else {
        _loader.check();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    _loader.setVisible(_ticker && _active);
  }

  Future<void> _run(Future<void> Function() action) async {
    final shown = _loader.value;
    if (_launching || !_ticker || !_active) return;
    if (shown == null || !shown.isCurrent()) {
      _loader.refresh();
      return;
    }
    setState(() {
      _launching = true;
      _launchFailed = false;
    });
    try {
      await action();
    } catch (_) {
      if (mounted && _ticker && _active && shown.isCurrent()) {
        _launchFailed = true;
      }
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  @override
  void dispose() {
    widget.state.removeListener(_check);
    _loader.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(widget.state.uiLanguage);
    if (_loader.failed || _launchFailed) {
      return _CollectionStatus(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                i18n.t('practice.collections.load_failed'),
                key: const ValueKey('practice-collections-error'),
              ),
              const SizedBox(height: 12),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () {
                  _launchFailed = false;
                  _loader.refresh();
                },
                child: Text(i18n.t('practice.recovery.retry')),
              ),
            ],
          ),
        ),
      );
    }
    final value = _loader.value;
    final loading = value == null || !value.isCurrent();
    if (!loading) _shown = value;
    final shown = _shown;
    final content = shown == null
        ? const SizedBox.shrink()
        : PracticeCollectionsScope(
            entries: shown,
            run: _run,
            canLaunch: () => mounted && _ticker && _active && shown.isCurrent(),
            child: _RetainedCollectionBody(
              key: const ValueKey('practice-collections-ready'),
              loading: loading,
              builder: (context) => widget.builder(context, shown),
            ),
          );
    return Stack(
      fit: StackFit.expand,
      children: [
        // Keep expansion/scroll state while a transient write invalidates data.
        // Hidden content cannot be read, tapped or announced as current.
        Offstage(
          offstage: loading,
          child: TickerMode(enabled: !loading, child: content),
        ),
        if (_launching || loading)
          Positioned.fill(
            child: ColoredBox(
              color: Theme.of(context).colorScheme.surface,
              child: _CollectionStatus(
                child: StudySearchLoadingView(
                  key: loading
                      ? const ValueKey('practice-collections-loading')
                      : const ValueKey('practice-collections-launching'),
                  label: i18n.t('processing'),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _RetainedCollectionBody extends StatefulWidget {
  const _RetainedCollectionBody({
    super.key,
    required this.loading,
    required this.builder,
  });
  final bool loading;
  final WidgetBuilder builder;
  @override
  State<_RetainedCollectionBody> createState() => _RetainedBodyState();
}

class _CollectionStatus extends StatelessWidget {
  const _CollectionStatus({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      Center(child: SingleChildScrollView(child: child));
}

class _RetainedBodyState extends State<_RetainedCollectionBody> {
  Widget? _content;
  @override
  Widget build(BuildContext context) {
    if (!widget.loading) _content = widget.builder(context);
    return _content ?? const SizedBox.shrink();
  }
}

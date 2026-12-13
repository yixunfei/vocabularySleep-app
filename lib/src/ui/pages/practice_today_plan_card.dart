import 'dart:async';

import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../services/learning/learning_today_plan.dart';
import '../../services/learning/learning_today_plan_loader.dart';
import '../../state/app_state.dart';

class PracticeTodayPlanCard extends StatefulWidget {
  const PracticeTodayPlanCard({
    super.key,
    required this.state,
    required this.i18n,
    required this.onStart,
  });

  final AppState state;
  final AppI18n i18n;
  final ValueChanged<LearningTodayPlan> onStart;

  @override
  State<PracticeTodayPlanCard> createState() => _PracticeTodayPlanCardState();
}

class _PracticeTodayPlanCardState extends State<PracticeTodayPlanCard>
    with WidgetsBindingObserver {
  Timer? _timer;
  late final LearningTodayPlanLoader _loader;
  bool _tickerVisible = false;
  bool _appActive = true;

  @override
  void initState() {
    super.initState();
    _loader = LearningTodayPlanLoader(
      () => widget.state.learningTodayPlanAsync(),
    )..addListener(_onChanged);
    WidgetsBinding.instance.addObserver(this);
    _appActive =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _refresh());
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
    _tickerVisible = tickerEnabled && routeCurrent;
    _loader.setVisible(_tickerVisible && _appActive);
  }

  @override
  void didUpdateWidget(PracticeTodayPlanCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loader.refresh();
  }

  void _refresh() {
    if (mounted && _appActive && (ModalRoute.of(context)?.isCurrent ?? true)) {
      _loader.refresh();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
    _loader.setVisible(_tickerVisible && _appActive);
    if (_appActive) _refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _loader.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final plan = _loader.plan;
    final i18n = widget.i18n;
    final summary = _loader.failed
        ? i18n.t('practice.today.load_failed')
        : plan == null
        ? i18n.t('processing')
        : plan.goalScopeMismatch
        ? i18n.t('practice.today.mismatch')
        : i18n.t(
            'practice.today.summary',
            params: {
              'review': plan.due.length,
              'new': plan.fresh.length,
              'later': plan.overflowCount,
            },
          );
    return Card(
      key: const ValueKey('practice-today-plan'),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        i18n.t('practice.today.title'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        summary,
                        key: const ValueKey('practice-today-summary'),
                      ),
                    ],
                  ),
                ),
                if (plan != null && !plan.goalScopeMismatch)
                  IconButton(
                    tooltip: i18n.t('ai.plan.explain'),
                    icon: const Icon(Icons.info_outline),
                    onPressed: _loader.busy
                        ? null
                        : () => unawaited(
                            _loader.explain(
                              (confirmed) =>
                                  unawaited(_explain(context, i18n, confirmed)),
                            ),
                          ),
                  ),
              ],
            ),
            if (plan != null && !plan.goalScopeMismatch && plan.queue.isEmpty)
              Text(i18n.t('practice.today.done')),
            Text(
              i18n.t('practice.today.scope_hint'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_loader.changed) Text(i18n.t('practice.today.changed')),
            if (_loader.failed)
              TextButton(
                onPressed: _loader.refresh,
                child: Text(i18n.t('practice.recovery.retry')),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('practice-today-start'),
              style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed:
                  _loader.busy ||
                      plan == null ||
                      plan.goalScopeMismatch ||
                      plan.queue.isEmpty
                  ? null
                  : () => unawaited(_loader.start(widget.onStart)),
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(i18n.t('practice.today.start')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _explain(
    BuildContext context,
    AppI18n i18n,
    LearningTodayPlan plan,
  ) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(i18n.t('ai.plan.explain')),
      content: Text(
        i18n.t(
          'ai.plan.counts',
          params: {
            'review': plan.due.length,
            'fresh': plan.fresh.length,
            'overflow': plan.overflowCount,
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(i18n.t('ai.cancel')),
        ),
      ],
    ),
  );
}

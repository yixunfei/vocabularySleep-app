import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../services/learning/learning_today_plan.dart';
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
  bool _changed = false;
  bool _loadFailed = false;
  LearningTodayPlan? _lastVisiblePlan;

  LearningTodayPlan? _readPlan() {
    try {
      final result = widget.state.learningTodayPlan();
      _loadFailed = false;
      return result;
    } catch (_) {
      _loadFailed = true;
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Covers idle midnight and time-based due transitions without AppState edits.
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _refresh());
  }

  void _refresh() {
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _start(LearningTodayPlan shown) {
    final current = _readPlan();
    final sameDay = current?.generatedAt;
    if (current == null ||
        current.wordbookId != shown.wordbookId ||
        current.revision != shown.revision ||
        sameDay!.year != shown.generatedAt.year ||
        sameDay.month != shown.generatedAt.month ||
        sameDay.day != shown.generatedAt.day ||
        !listEquals(
          current.queue.map((e) => e.id).toList(),
          shown.queue.map((e) => e.id).toList(),
        )) {
      setState(() => _changed = true);
      return;
    }
    widget.onStart(shown);
  }

  @override
  Widget build(BuildContext context) {
    // Navigator disables tickers once an opaque route covers this card.
    // Depend on that inherited state so returning always reads a fresh plan.
    final plan = TickerMode.valuesOf(context).enabled
        ? (_lastVisiblePlan = _readPlan())
        : _lastVisiblePlan;
    final i18n = widget.i18n;
    final summary = _loadFailed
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
            Text(
              i18n.t('practice.today.title'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(summary, key: const ValueKey('practice-today-summary')),
            if (plan != null && !plan.goalScopeMismatch && plan.queue.isEmpty)
              Text(i18n.t('practice.today.done')),
            Text(
              i18n.t('practice.today.scope_hint'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_changed) Text(i18n.t('practice.today.changed')),
            if (_loadFailed)
              TextButton(
                onPressed: () => setState(() {}),
                child: Text(i18n.t('practice.recovery.retry')),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('practice-today-start'),
              style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: plan == null || plan.queue.isEmpty
                  ? null
                  : () => _start(plan),
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(i18n.t('practice.today.start')),
            ),
          ],
        ),
      ),
    );
  }
}

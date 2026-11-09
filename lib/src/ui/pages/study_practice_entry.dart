import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/module_system/module_id.dart';
import '../../i18n/app_i18n.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import '../../services/learning/learning_today_plan_loader.dart';
import '../module/module_access.dart';
import 'practice_recovery_page.dart';

/// Opens the authoritative practice preview, never constructs a second queue.
class StudyPracticeEntry extends ConsumerWidget {
  const StudyPracticeEntry({super.key, required this.onOpenPractice});
  final VoidCallback onOpenPractice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(
      appStateProvider.select(
        (s) => (
          s.uiLanguage,
          s.isModuleEnabled(ModuleIds.practice),
          s.busy,
          s.wordbookImportActive,
          s.selectedWordbook?.id,
          s.selectedWordbookLoaded,
          s.wordsVersion,
        ),
      ),
    );
    final state = ref.read(appStateProvider);
    if (!state.isModuleEnabled(ModuleIds.practice)) {
      return const SizedBox.shrink();
    }
    final i18n = AppI18n(state.uiLanguage);
    return ValueListenableBuilder<int>(
      valueListenable: state.practiceRevisionListenable,
      builder: (context, _, _) => _StudyPracticeEntryBody(
        state: state,
        i18n: i18n,
        onOpenPractice: onOpenPractice,
      ),
    );
  }
}

class _StudyPracticeEntryBody extends StatefulWidget {
  const _StudyPracticeEntryBody({
    required this.state,
    required this.i18n,
    required this.onOpenPractice,
  });
  final AppState state;
  final AppI18n i18n;
  final VoidCallback onOpenPractice;
  @override
  State<_StudyPracticeEntryBody> createState() =>
      _StudyPracticeEntryBodyState();
}

class _StudyPracticeEntryBodyState extends State<_StudyPracticeEntryBody>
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
    _appActive =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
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
  void didUpdateWidget(_StudyPracticeEntryBody oldWidget) {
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

  String _summary(AppState state, AppI18n i18n) {
    if (state.busy || state.wordbookImportActive) return i18n.t('processing');
    if (state.selectedWordbook == null) return i18n.t('noWordbookYet');
    if (!state.selectedWordbookLoaded) {
      return i18n.t('study.wordbook.action.load_current');
    }
    if (_loader.failed) return i18n.t('practice.today.load_failed');
    final plan = _loader.plan;
    if (plan == null) return i18n.t('processing');
    if (plan.goalScopeMismatch) return i18n.t('practice.today.mismatch');
    return i18n.t(
      'practice.today.summary',
      params: {
        'review': plan.due.length,
        'new': plan.fresh.length,
        'later': plan.overflowCount,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final i18n = widget.i18n;
    final locked = state.busy || state.wordbookImportActive;
    final summary = _summary(state, i18n);
    final media = MediaQuery.of(context);
    final tight = media.size.height - media.viewInsets.bottom < 560;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!tight)
            Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis),
          Row(
            children: [
              IconButton.filledTonal(
                key: const ValueKey('study-practice-continue'),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                tooltip: i18n.t('practice.recovery.entry'),
                icon: const Icon(Icons.history_rounded),
                onPressed: locked
                    ? null
                    : () => pushModuleRoute<void>(
                        context,
                        state: state,
                        moduleId: ModuleIds.practice,
                        builder: (_) => const PracticeRecoveryPage(),
                      ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  label: summary,
                  child: FilledButton.icon(
                    key: const ValueKey('study-practice-plan'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    icon: const Icon(Icons.today_rounded),
                    label: Text(
                      i18n.t('practice.today.title'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: locked
                        ? null
                        : () {
                            if (ensureModuleRouteAccess(
                              context,
                              state: state,
                              moduleId: ModuleIds.practice,
                            )) {
                              widget.onOpenPractice();
                            }
                          },
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

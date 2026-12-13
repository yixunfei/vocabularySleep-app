import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/module_system/module_id.dart';
import '../../i18n/app_i18n.dart';
import '../../state/app_state_provider.dart';
import '../../services/app_log_service.dart';
import '../module/module_access.dart';
import 'practice_session_page.dart';

part 'practice_recovery_widgets.dart';

class PracticeRecoveryPage extends ConsumerStatefulWidget {
  const PracticeRecoveryPage({super.key});
  @override
  ConsumerState<PracticeRecoveryPage> createState() =>
      _PracticeRecoveryPageState();
}

class _PracticeRecoveryPageState extends ConsumerState<PracticeRecoveryPage> {
  final List<Map<String, Object?>> _rows = [];
  bool _loading = true;
  bool _requested = false;
  bool _working = false;
  bool _hasMore = false;
  int _offset = 0;
  int? _listedRevision;
  bool _refreshScheduled = false;
  String? _errorKey;
  String? _failedSessionId;

  Future<void> _load({bool more = false}) async {
    if (_working || (_loading && more)) return;
    final state = ref.read(appStateProvider);
    if (state.isDisposed || !state.isModuleEnabled(ModuleIds.practice)) return;
    final revision = state.practiceRevisionListenable.value;
    _requested = true;
    setState(() => _loading = true);
    try {
      final rows = await state.listPracticeRecovery(
        limit: 50,
        offset: more ? _offset : 0,
      );
      if (!mounted) return;
      setState(() {
        if (!more) {
          _rows.clear();
          _offset = 0;
        }
        final ids = _rows.map((r) => r['session_id']).toSet();
        _rows.addAll(rows.where((r) => ids.add(r['session_id'])));
        _offset += rows.length;
        _hasMore = rows.length == 50;
        _listedRevision = revision;
        _errorKey = null;
        _failedSessionId = null;
      });
    } catch (error, stack) {
      AppLogService.instance.e(
        'practice',
        'Saved practice list failed',
        error: error,
        stackTrace: stack,
      );
      if (mounted) {
        setState(() {
          _failedSessionId = null;
          _errorKey = error is UnsupportedError
              ? 'practice.recovery.unsupported'
              : 'practice.recovery.load_failed';
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _resume(String id) async {
    if (_working || _loading) return;
    final state = ref.read(appStateProvider);
    if (!state.isModuleEnabled(ModuleIds.practice)) return;
    setState(() => _working = true);
    try {
      final pinned = _rows.any(
        (row) =>
            row['session_id'] == id &&
            row['recoverability'] == 'pinned_content',
      );
      final page = pinned
          ? PracticeSessionPage.pinned(
              await state.readPinnedPracticeRecovery(id),
            )
          : PracticeSessionPage.recovered(await state.readPracticeRecovery(id));
      if (!mounted ||
          state.isDisposed ||
          !state.isModuleEnabled(ModuleIds.practice)) {
        return;
      }
      await pushModuleRoute<void>(
        context,
        state: state,
        moduleId: ModuleIds.practice,
        builder: (_) => page,
      );
      if (!mounted) return;
      setState(() => _working = false);
      await _load();
    } catch (error, stack) {
      AppLogService.instance.e(
        'practice',
        'Saved practice resume failed',
        error: error,
        stackTrace: stack,
      );
      if (mounted) {
        setState(() {
          _errorKey = 'practice.recovery.resume_failed';
          _failedSessionId = id;
        });
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _end(String id) async {
    if (_working || _loading) return;
    final state = ref.read(appStateProvider);
    final i18n = AppI18n(state.uiLanguage);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(i18n.t('practice.recovery.end_title')),
        content: Text(i18n.t('practice.recovery.end_hint')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(i18n.t('cancel')),
          ),
          FilledButton(
            key: const ValueKey('practice-recovery-confirm-end'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(i18n.t('practice.recovery.end')),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        state.isDisposed ||
        !state.isModuleEnabled(ModuleIds.practice)) {
      return;
    }
    setState(() => _working = true);
    try {
      await state.setPracticeRecoveryStatus(id, 'abandoned');
      if (!mounted) return;
      setState(() => _working = false);
      await _load();
    } catch (error, stack) {
      AppLogService.instance.e(
        'practice',
        'Saved practice end failed',
        error: error,
        stackTrace: stack,
      );
      if (mounted) {
        setState(() {
          _errorKey = 'practice.recovery.load_failed';
          _failedSessionId = null;
        });
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final shell = ref.watch(
      appStateProvider.select(
        (s) => (s.uiLanguage, s.isModuleEnabled(ModuleIds.practice)),
      ),
    );
    final i18n = AppI18n(shell.$1);
    final state = ref.read(appStateProvider);
    return ValueListenableBuilder<int>(
      valueListenable: state.practiceRevisionListenable,
      builder: (context, revision, _) =>
          _buildContent(context, i18n, shell.$2, revision),
    );
  }

  void _queueVisibleRefresh(BuildContext context, bool enabled, int revision) {
    // A result can replace its route for another round, completing _resume's
    // wait early. Track committed changes and reload when this list is visible.
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (enabled &&
        current &&
        !_working &&
        !_refreshScheduled &&
        (!_requested ||
            (!_loading && _errorKey == null && _listedRevision != revision))) {
      _refreshScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _refreshScheduled = false;
        if (mounted &&
            (ModalRoute.isCurrentOf(context) ?? true) &&
            !_working &&
            (!_loading || !_requested)) {
          unawaited(_load());
        }
      });
    }
  }

  Widget _buildContent(
    BuildContext context,
    AppI18n i18n,
    bool enabled,
    int revision,
  ) {
    _queueVisibleRefresh(context, enabled, revision);
    return Scaffold(
      appBar: AppBar(title: Text(i18n.t('practice.recovery.title'))),
      body: !enabled
          ? ModuleDisabledView(i18n: i18n, moduleId: ModuleIds.practice)
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(i18n.t('practice.recovery.hint')),
                    if (_loading || _working)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Semantics(
                          liveRegion: true,
                          label: i18n.t('processing'),
                          child: const LinearProgressIndicator(),
                        ),
                      ),
                    if (_errorKey != null)
                      _PracticeRecoveryError(
                        i18n: i18n,
                        messageKey: _errorKey!,
                        onRetry:
                            _errorKey == 'practice.recovery.unsupported' ||
                                _working ||
                                _loading
                            ? null
                            : () => _failedSessionId == null
                                  ? _load()
                                  : _resume(_failedSessionId!),
                      ),
                    if (_rows.isEmpty && !_loading && _errorKey == null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 32),
                        child: Text(i18n.t('practice.recovery.empty')),
                      ),
                    ..._rows.map(
                      (row) => _PracticeRecoveryTile(
                        row: row,
                        i18n: i18n,
                        enabled: !_working && !_loading,
                        onResume: () => _resume(row['session_id'] as String),
                        onEnd: () => _end(row['session_id'] as String),
                      ),
                    ),
                    if (_hasMore)
                      TextButton(
                        onPressed: _loading || _working
                            ? null
                            : () => _load(more: true),
                        child: Text(i18n.t('practice.recovery.more')),
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}

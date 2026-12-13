import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../i18n/app_i18n.dart';
import '../../models/lexicon_restore_preview_v2.dart';
import '../../services/app_log_service.dart';
import '../../services/lexicon_package_directory_selection.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import '../reading/reading_archive_page.dart';

/// Portable backup for the opt-in canonical runtime, including retained packages.
class LexiconBackupPage extends ConsumerStatefulWidget {
  const LexiconBackupPage({super.key});
  @override
  ConsumerState<LexiconBackupPage> createState() => _LexiconBackupPageState();
}

class _LexiconBackupPageState extends ConsumerState<LexiconBackupPage> {
  ({AppState owner, LexiconRestorePreviewV2 preview})? _review;
  String? _requestId, _backupPath, _error;
  bool _working = false, _committing = false;

  Future<void> _choose({required bool restore}) async {
    if (_working) return;
    setState(() {
      _working = true;
      _error = null;
    });
    LexiconPackageDirectorySelection? selection;
    try {
      final state = ref.read(appStateProvider);
      final i18n = AppI18n(state.uiLanguage);
      if (restore) {
        selection = await LexiconPackageDirectorySelection.pickBackup(
          i18n.t('lexicon.backup.choose_restore'),
        );
        if (selection == null || !mounted) return;
        final previous = _review;
        setState(() {
          _review = null;
          _requestId = null;
        });
        if (previous != null) await _discard(previous);
        if (!mounted) return;
        await selection.stageBackupMedia();
        if (!mounted) return;
        final preview = await state.previewLexiconApplicationRestore(
          selection.path,
          sessionBound: true,
        );
        final review = (owner: state, preview: preview);
        if (mounted) {
          setState(() {
            _review = review;
            _requestId = const Uuid().v4();
          });
        } else {
          await _discard(review);
        }
      } else {
        selection =
            await LexiconPackageDirectorySelection.pickBackupDestination(
              i18n.t('lexicon.backup.create'),
            );
        if (selection == null || !mounted) return;
        setState(() => _committing = true);
        final result = await state.backupLexiconApplication(selection.path);
        final published = await selection.publishBackup(result);
        if (mounted) setState(() => _backupPath = published);
      }
    } catch (error, stack) {
      _report(
        error,
        stack,
        restore
            ? 'lexicon.backup.preview_failed'
            : 'lexicon.backup.create_failed',
      );
    } finally {
      try {
        await selection?.release();
      } catch (error, stackTrace) {
        AppLogService.instance.e(
          'lexicon',
          'Could not release selected backup directory staging',
          error: error,
          stackTrace: stackTrace,
        );
      }
      if (mounted) {
        setState(() {
          _working = false;
          _committing = false;
        });
      }
    }
  }

  Future<void> _confirm() async {
    final review = _review;
    final request = _requestId;
    if (_working || review == null || request == null) return;
    setState(() {
      _working = true;
      _committing = true;
      _error = null;
    });
    try {
      await review.owner.confirmLexiconApplicationRestore(
        review.preview,
        request,
      );
    } catch (error, stack) {
      _report(error, stack, 'lexicon.backup.restore_failed');
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _committing = false;
        });
      }
    }
  }

  @override
  void dispose() {
    if (_review case final review?) unawaited(_discard(review));
    super.dispose();
  }

  Future<void> _discard(
    ({AppState owner, LexiconRestorePreviewV2 preview}) review,
  ) async {
    try {
      await review.owner.discardLexiconApplicationRestore(review.preview);
    } catch (error, stackTrace) {
      AppLogService.instance.e(
        'lexicon',
        'Could not release restore preview',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _report(Object error, StackTrace stack, String key) {
    AppLogService.instance.e(
      'lexicon',
      'Portable backup operation failed',
      error: error,
      stackTrace: stack,
    );
    if (mounted) setState(() => _error = key);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    final i18n = AppI18n(state.uiLanguage);
    final pending = state.lexiconRestartRequired;
    return PopScope(
      canPop: !_committing && !pending,
      child: Scaffold(
        appBar: AppBar(
          title: Text(i18n.t('lexicon.backup.title')),
          automaticallyImplyLeading: !pending,
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                children: [
                  _content(i18n, pending),
                  _footer(i18n, pending, state.canRestoreLexiconOnRestart),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(AppI18n i18n, bool pending) => Expanded(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            i18n.t(pending ? 'lexicon.backup.restart' : 'lexicon.backup.scope'),
            key: ValueKey(
              pending ? 'lexicon-backup-restart' : 'lexicon-backup-scope',
            ),
          ),
          const SizedBox(height: 12),
          Text(i18n.t('lexicon.backup.exclusions')),
          if (!pending && !_working) ReadingArchiveEntry(i18n: i18n),
          if (_backupPath != null) ...[
            const SizedBox(height: 16),
            Text(
              i18n.t('lexicon.backup.created'),
              key: const ValueKey('lexicon-backup-created'),
            ),
            SelectableText(_backupPath!),
          ],
          if (_review?.preview case final preview?) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      i18n.t('lexicon.backup.review'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      i18n.t(
                        'lexicon.backup.statistics',
                        params: {
                          'books': preview.books,
                          'words': preview.words,
                          'packages': preview.packages,
                        },
                      ),
                      key: const ValueKey('lexicon-backup-statistics'),
                    ),
                    Text(
                      i18n.t(
                        'reading.archive.restored_count',
                        params: {'count': preview.readings},
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(i18n.t('lexicon.backup.confirm_note')),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _footer(AppI18n i18n, bool pending, bool canRestore) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_working) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text(i18n.t('lexicon.backup.working')),
          const SizedBox(height: 8),
        ],
        if (_error != null && !pending) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              i18n.t(_error!),
              key: const ValueKey('lexicon-backup-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (!pending) ...[
          OutlinedButton(
            key: const ValueKey('lexicon-backup-create'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: _working ? null : () => _choose(restore: false),
            child: Text(i18n.t('lexicon.backup.create')),
          ),
          if (canRestore) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              key: const ValueKey('lexicon-backup-choose'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: _working ? null : () => _choose(restore: true),
              child: Text(i18n.t('lexicon.backup.choose_restore')),
            ),
          ],
          if (_review != null) ...[
            const SizedBox(height: 8),
            FilledButton(
              key: const ValueKey('lexicon-backup-confirm'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: _working ? null : _confirm,
              child: Text(
                i18n.t(
                  _error == null
                      ? 'lexicon.backup.confirm'
                      : 'lexicon.backup.retry',
                ),
              ),
            ),
          ],
        ],
      ],
    ),
  );
}

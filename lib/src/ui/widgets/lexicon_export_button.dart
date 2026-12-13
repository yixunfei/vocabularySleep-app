import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../i18n/app_i18n.dart';
import '../../models/lexicon_wordbook_export_v2.dart';
import '../../services/app_log_service.dart';
import '../../services/lexicon_package_directory_selection.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';

class LexiconExportButton extends ConsumerStatefulWidget {
  const LexiconExportButton({super.key, required this.wordbookId});
  final int wordbookId;

  @override
  ConsumerState<LexiconExportButton> createState() =>
      _LexiconExportButtonState();
}

class _LexiconExportButtonState extends ConsumerState<LexiconExportButton> {
  bool _working = false;

  Future<void> _export(AppI18n i18n) async {
    if (_working) return;
    setState(() => _working = true);
    LexiconPackageDirectorySelection? selection;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(i18n.t('lexicon.export.title')),
          content: Text(i18n.t('lexicon.export.scope')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(i18n.t('cancel')),
            ),
            TextButton(
              key: const ValueKey('lexicon-export-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(i18n.t('lexicon.export.title')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final state = ref.read(appStateProvider);
      final String? directory;
      if (state.canImportLexiconCollection(widget.wordbookId)) {
        selection =
            await LexiconPackageDirectorySelection.pickBackupDestination(
              i18n.t('lexicon.export.title'),
            );
        directory = selection?.path;
      } else {
        directory = await FilePicker.platform.getDirectoryPath(
          dialogTitle: i18n.t('lexicon.export.title'),
          lockParentWindow: true,
        );
      }
      if (directory == null || !mounted) return;
      final result = await ref
          .read(appStateProvider)
          .exportLexiconBook(widget.wordbookId, directory);
      final path =
          await selection?.publishCollection(result) ?? result.directory;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(i18n.t('lexicon.export.saved', params: {'path': path})),
        ),
      );
    } catch (error, stackTrace) {
      AppLogService.instance.e(
        'lexicon',
        'Content export failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            i18n.t(
              error is LexiconCollectionReconciliationRequired
                  ? 'lexicon.export.reconcile_required'
                  : 'lexicon.export.failed',
            ),
          ),
        ),
      );
    } finally {
      try {
        await selection?.release();
      } catch (error, stackTrace) {
        AppLogService.instance.e(
          'lexicon',
          'Could not release export staging',
          error: error,
          stackTrace: stackTrace,
        );
      }
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    if (!state.canExportLexiconBook(widget.wordbookId)) {
      return const SizedBox.shrink();
    }
    final i18n = AppI18n(state.uiLanguage);
    if (_working) {
      return SizedBox(
        width: 48,
        height: 48,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: CircularProgressIndicator(
            key: const ValueKey('lexicon-export-loading'),
            semanticsLabel: i18n.t('processing'),
            strokeWidth: 2,
          ),
        ),
      );
    }
    return IconButton(
      key: const ValueKey('lexicon-export'),
      tooltip: i18n.t('lexicon.export.title'),
      onPressed: () => _export(i18n),
      icon: const Icon(Icons.file_download_outlined),
    );
  }
}

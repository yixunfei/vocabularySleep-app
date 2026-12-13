import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../i18n/app_i18n.dart';
import '../../models/lexicon_collection_import_v2.dart';
import '../../models/lexicon_wordbook_export_v2.dart';
import '../../models/wordbook.dart';
import '../../services/app_log_service.dart';
import '../../services/lexicon_package_directory_selection.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import '../wordbook_localization.dart';

class LexiconCollectionImportPage extends ConsumerStatefulWidget {
  const LexiconCollectionImportPage({super.key, required this.book});
  final Wordbook book;

  @override
  ConsumerState<LexiconCollectionImportPage> createState() =>
      _LexiconCollectionImportPageState();
}

class _LexiconCollectionImportPageState
    extends ConsumerState<LexiconCollectionImportPage> {
  LexiconPackageDirectorySelection? _selection;
  LexiconCollectionImportV2? _preview, _result;
  String? _error, _identity;
  bool _working = false;

  @override
  void dispose() {
    if (!_working) unawaited(_release());
    super.dispose();
  }

  Future<void> _release() async {
    final selection = _selection;
    _selection = null;
    try {
      await selection?.release();
    } catch (error, stack) {
      AppLogService.instance.e(
        'lexicon',
        'Could not release collection staging',
        error: error,
        stackTrace: stack,
      );
    }
  }

  Future<void> _run(AppI18n i18n, {required bool confirm}) async {
    if (_working) return;
    final state = ref.read(appStateProvider);
    setState(() {
      _working = true;
      _error = _identity = null;
      _result = null;
    });
    try {
      if (!confirm) {
        await _release();
        _preview = null;
        if (!mounted) return;
        _selection = await LexiconPackageDirectorySelection.pickCollection(
          i18n.t('lexicon.collection_import.choose'),
        );
      }
      if (_selection == null || !mounted) return;
      final result = await state.importLexiconCollection(
        widget.book.id,
        _selection!.path,
        confirmedPreview: confirm ? _preview : null,
      );
      if (confirm) {
        _result = result;
        _preview = null;
        await _release();
      } else {
        _preview = result;
      }
    } catch (error, stack) {
      AppLogService.instance.e(
        'lexicon',
        'Collection import failed',
        error: error,
        stackTrace: stack,
      );
      final problem = error is LexiconCollectionImportException
          ? error.problem
          : null;
      _error = switch (problem) {
        LexiconCollectionImportProblem.wrongCollection =>
          'lexicon.collection_import.wrong_target',
        LexiconCollectionImportProblem.package =>
          'lexicon.collection_import.package',
        LexiconCollectionImportProblem.member =>
          'lexicon.collection_import.member',
        LexiconCollectionImportProblem.changed =>
          'lexicon.collection_import.changed',
        LexiconCollectionImportProblem.invalid =>
          'lexicon.collection_import.invalid',
        null when error is LexiconCollectionReconciliationRequired =>
          'lexicon.export.reconcile_required',
        null when error is FormatException || !confirm =>
          'lexicon.collection_import.invalid',
        null => 'lexicon.collection_import.write_failed',
      };
      _identity = error is LexiconCollectionImportException
          ? error.identity
          : null;
      if (!confirm ||
          problem != null ||
          error is FormatException ||
          error is LexiconCollectionReconciliationRequired) {
        _preview = null;
        await _release();
      }
    } finally {
      if (mounted) {
        setState(() => _working = false);
      } else {
        await _release();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    final i18n = AppI18n(state.uiLanguage);
    final book = localizedWordbookName(i18n, widget.book);
    final preview = _preview;
    final result = _result;
    final enabled = !_working && !state.busy;
    return PopScope(
      canPop: !_working,
      child: Scaffold(
        appBar: AppBar(title: Text(i18n.t('lexicon.collection_import.title'))),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(book, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(i18n.t('lexicon.collection_import.scope')),
                if (_working) const LinearProgressIndicator(),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      i18n.t(error, params: {'identity': _identity}),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (preview != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      i18n.t(
                        'lexicon.collection_import.preview',
                        params: {
                          'added': preview.added,
                          'existing': preview.existing,
                        },
                      ),
                    ),
                  ),
                if (result != null)
                  Text(
                    i18n.t(
                      'lexicon.collection_import.done',
                      params: {'added': result.added},
                    ),
                  ),
                const SizedBox(height: 12),
                if (preview != null)
                  FilledButton(
                    key: const ValueKey('lexicon-collection-confirm'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: enabled ? () => _run(i18n, confirm: true) : null,
                    child: Text(i18n.t('lexicon.collection_import.title')),
                  ),
                OutlinedButton(
                  key: const ValueKey('lexicon-collection-choose'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: enabled ? () => _run(i18n, confirm: false) : null,
                  child: Text(i18n.t('lexicon.collection_import.choose')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

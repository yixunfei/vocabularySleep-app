import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../i18n/app_i18n.dart';
import '../../models/lexicon_book_update_preview_v2.dart';
import '../../models/lexicon_book_update_v2.dart';
import '../../services/app_log_service.dart';
import '../../services/lexicon_package_directory_selection.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import '../widgets/lexicon_update_summary.dart';

class LexiconBookUpdatePage extends ConsumerStatefulWidget {
  const LexiconBookUpdatePage({super.key, required this.wordbookId})
    : _directoryPreview = null,
      _directoryBookName = null;

  LexiconBookUpdatePage.directory({
    super.key,
    required LexiconBookUpdatePreviewV2 preview,
    required String bookName,
  }) : wordbookId = preview.wordbookId,
       _directoryPreview = preview,
       _directoryBookName = bookName;

  final int wordbookId;
  final LexiconBookUpdatePreviewV2? _directoryPreview;
  final String? _directoryBookName;

  @override
  ConsumerState<LexiconBookUpdatePage> createState() =>
      _LexiconBookUpdatePageState();
}

class _LexiconBookUpdatePageState extends ConsumerState<LexiconBookUpdatePage> {
  LexiconBookUpdatePreviewV2? _preview;
  LexiconBookUpdateV2? _result;
  String? _requestId;
  String? _sourceName;
  String? _errorKey;
  bool _working = false;
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    _preview = widget._directoryPreview;
    _sourceName = widget._directoryBookName;
    if (_preview != null) _requestId = const Uuid().v4();
  }

  Future<void> _choose(AppI18n i18n) async {
    if (_working) return;
    setState(() => _working = true);
    LexiconPackageDirectorySelection? selection;
    try {
      final picked = await LexiconPackageDirectorySelection.pick(
        i18n.t('lexicon.update.choose'),
      );
      selection = picked;
      if (picked == null || !mounted) return;
      setState(() {
        _preview = null;
        _requestId = null;
        _errorKey = null;
        _sourceName = picked.name;
      });
      final preview = await ref
          .read(appStateProvider)
          .previewLexiconBookUpdate(picked.path, wordbookId: widget.wordbookId);
      if (!mounted) return;
      setState(() {
        _preview = preview;
        _requestId = const Uuid().v4();
      });
    } catch (error, stackTrace) {
      if (mounted && selection == null) {
        setState(() {
          _preview = null;
          _requestId = null;
          _sourceName = null;
        });
      }
      _report(error, stackTrace, 'lexicon.update.preview_failed');
    } finally {
      try {
        await selection?.release();
      } catch (error, stackTrace) {
        AppLogService.instance.e(
          'lexicon',
          'Could not release selected directory staging',
          error: error,
          stackTrace: stackTrace,
        );
      }
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _apply() async {
    final preview = _preview;
    final requestId = _requestId;
    if (_working || preview == null || requestId == null) return;
    setState(() {
      _working = true;
      _applying = true;
      _errorKey = null;
    });
    try {
      final result = await ref
          .read(appStateProvider)
          .updateLexiconBook(
            preview.directory,
            wordbookId: preview.wordbookId,
            expectedGeneration: preview.expectedGeneration,
            expectedPackageId: preview.packageId,
            requestId: requestId,
          );
      if (mounted) setState(() => _result = result);
    } catch (error, stackTrace) {
      // Keep this exact request and package for lost-acknowledgement retries.
      _report(error, stackTrace, 'lexicon.update.apply_failed');
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _applying = false;
        });
      }
    }
  }

  void _report(Object error, StackTrace stackTrace, String key) {
    AppLogService.instance.e(
      'lexicon',
      'Book update failed',
      error: error,
      stackTrace: stackTrace,
    );
    if (mounted) setState(() => _errorKey = key);
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(ref.watch(appStateProvider).uiLanguage);
    return PopScope(
      canPop: !_applying,
      child: Scaffold(
        appBar: AppBar(title: Text(i18n.t('lexicon.update.title'))),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_result != null ||
                              widget._directoryPreview == null)
                            Text(
                              i18n.t(
                                _result == null
                                    ? 'lexicon.update.scope'
                                    : 'lexicon.update.complete',
                              ),
                            ),
                          if (_sourceName != null) ...[
                            const SizedBox(height: 16),
                            Text(
                              _sourceName!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                          if (_preview != null) ...[
                            const SizedBox(height: 16),
                            LexiconUpdateSummary(
                              i18n: i18n,
                              preview: _preview!,
                              result: _result,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              i18n.t(
                                _result == null
                                    ? 'lexicon.update.review_note'
                                    : 'lexicon.update.conflict_help',
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  _footer(i18n),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _footer(AppI18n i18n) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_working) ...[
          const LinearProgressIndicator(
            key: ValueKey('lexicon-update-loading'),
          ),
          const SizedBox(height: 8),
          Text(
            i18n.t(
              _applying ? 'lexicon.update.applying' : 'lexicon.update.checking',
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_errorKey != null) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              i18n.t(_errorKey!),
              key: const ValueKey('lexicon-update-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_result != null)
          FilledButton(
            key: const ValueKey('lexicon-update-done'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: () => Navigator.pop(context),
            child: Text(
              i18n.t(
                widget._directoryPreview == null
                    ? 'lexicon.update.done'
                    : 'close',
              ),
            ),
          )
        else ...[
          if (widget._directoryPreview == null)
            OutlinedButton(
              key: const ValueKey('lexicon-update-choose'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: _working ? null : () => _choose(i18n),
              child: Text(i18n.t('lexicon.update.choose')),
            ),
          if (_preview != null) ...[
            const SizedBox(height: 8),
            FilledButton(
              key: const ValueKey('lexicon-update-apply'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: _working ? null : _apply,
              child: Text(
                i18n.t(
                  _errorKey == null
                      ? 'lexicon.update.apply'
                      : 'lexicon.update.retry',
                ),
              ),
            ),
          ],
        ],
      ],
    ),
  );
}

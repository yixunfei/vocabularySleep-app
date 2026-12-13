import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../i18n/app_i18n.dart';
import '../../models/lexicon_edit_draft_v2.dart';
import '../../models/lexicon_entry_v2.dart';
import '../../models/lexicon_local_media_reference_v2.dart';
import '../../models/lexicon_overlay_v2.dart';
import '../../models/word_entry.dart';
import '../../models/word_field.dart';
import '../../services/app_log_service.dart';
import '../../services/lexicon_local_media_draft_v2.dart';
import '../../services/lexicon_package_media_v2.dart';
import '../../state/app_state.dart';
import '../../state/app_state_provider.dart';
import '../widgets/lexicon_package_media_preview.dart';
import 'lexicon_value_editor_page.dart';

part 'lexicon_editor_form.dart';
part 'lexicon_editor_conflicts.dart';
part 'lexicon_editor_senses.dart';
part 'lexicon_editor_rich_fields.dart';
part 'lexicon_editor_media.dart';

class LexiconEditorPage extends ConsumerStatefulWidget {
  const LexiconEditorPage({super.key, required this.original});
  final WordEntry original;

  @override
  ConsumerState<LexiconEditorPage> createState() => _LexiconEditorPageState();
}

class _LexiconEditorPageState extends ConsumerState<LexiconEditorPage> {
  LexiconEditDraftV2? _draft;
  _LexiconForm? _form;
  List<LexiconOverlayOp>? _pending;
  String? _eventId;
  String? _errorKey;
  bool _working = true;
  bool _dirty = false;
  bool _acceptConflicts = false;
  List<bool> _useSource = [];
  final _mediaDrafts = <String, LexiconLocalMediaDraftV2>{};
  String? _mediaError;
  bool _saving = false;

  void _updateMediaEditor(VoidCallback change) => setState(change);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    if (!_saving) _releaseMediaDrafts();
    _form?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _working = true);
    try {
      final draft = await ref
          .read(appStateProvider)
          .loadLexiconEditDraft(widget.original);
      if (!mounted) return;
      _form?.dispose();
      _releaseMediaDrafts();
      setState(() {
        _draft = draft;
        _form = _LexiconForm(draft.current);
        _pending = null;
        _eventId = null;
        _dirty = false;
        _acceptConflicts = false;
        _useSource = List.filled(draft.conflicts.length, false);
        _errorKey = null;
        _mediaError = null;
      });
    } catch (_) {
      if (mounted) setState(() => _errorKey = 'lexicon.editor.load_failed');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<bool> _confirmDiscard() async {
    if (!_dirty && _pending == null) return true;
    final i18n = AppI18n(ref.read(appStateProvider).uiLanguage);
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(i18n.t('lexicon.editor.discard_title')),
            content: Text(i18n.t('lexicon.editor.discard_body')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(i18n.t('cancel')),
              ),
              TextButton(
                key: const ValueKey('lexicon-discard-confirm'),
                onPressed: () => Navigator.pop(context, true),
                child: Text(i18n.t('lexicon.editor.discard_confirm')),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _save() async {
    if (_working ||
        _draft == null ||
        (_draft!.conflicts.isNotEmpty && !_acceptConflicts)) {
      return;
    }
    if (_pending == null) {
      try {
        _pending = _form!.operations(_draft!.upstream);
        _eventId = const Uuid().v4();
      } on FormatException {
        setState(() => _errorKey = 'lexicon.editor.invalid');
        return;
      }
    }
    setState(() {
      _working = true;
      _saving = true;
      _errorKey = null;
    });
    try {
      await ref
          .read(appStateProvider)
          .saveLexiconEditDraft(
            _draft!,
            _pending!,
            eventId: _eventId!,
            media: _mediaDrafts.values.toList(growable: false),
          );
      if (!mounted) return;
      _releaseMediaDrafts();
      setState(() {
        _dirty = false;
        _pending = null;
        _working = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop(true);
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _working = false;
          _errorKey = 'lexicon.editor.save_failed';
        });
      }
    } finally {
      _saving = false;
      if (!mounted) _releaseMediaDrafts();
    }
  }

  void _resolveConflicts() {
    try {
      final resolved = _draft!.resolveConflicts(_useSource);
      _form?.dispose();
      setState(() {
        _form = _LexiconForm(resolved);
        _acceptConflicts = true;
        _dirty = true;
        _errorKey = null;
      });
    } on FormatException {
      setState(() => _errorKey = 'lexicon.editor.conflict_choices_invalid');
    }
  }

  Future<bool> _confirmRemoval() async {
    final i18n = AppI18n(ref.read(appStateProvider).uiLanguage);
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(i18n.t('lexicon.editor.remove_title')),
            content: Text(i18n.t('lexicon.editor.remove_body')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(i18n.t('cancel')),
              ),
              TextButton(
                key: const ValueKey('lexicon-remove-confirm'),
                onPressed: () => Navigator.pop(context, true),
                child: Text(i18n.t('lexicon.editor.remove')),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _reload() async {
    if (await _confirmDiscard() && mounted) {
      await _load();
    }
  }

  Widget _actions(AppI18n i18n) => SafeArea(
    child: Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_errorKey != null) ...[
                const SizedBox(height: 16),
                Text(
                  i18n.t(_errorKey!),
                  key: const ValueKey('lexicon-edit-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                TextButton(
                  key: const ValueKey('lexicon-reload'),
                  onPressed: _working ? null : _reload,
                  child: Text(i18n.t('lexicon.editor.reload')),
                ),
              ],
              const SizedBox(height: 24),
              FilledButton(
                key: const ValueKey('lexicon-save'),
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed:
                    _working ||
                        _form == null ||
                        ((_draft?.conflicts.isNotEmpty ?? false) &&
                            !_acceptConflicts)
                    ? null
                    : _save,
                child: Text(
                  i18n.t(_pending == null ? 'save' : 'lexicon.editor.retry'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    final i18n = AppI18n(state.uiLanguage);
    final editable =
        !_working &&
        _pending == null &&
        ((_draft?.conflicts.isEmpty ?? true) || _acceptConflicts);
    return PopScope(
      canPop: !_working && !_dirty && _pending == null,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || _working) return;
        if (await _confirmDiscard() && context.mounted) {
          setState(() {
            _dirty = false;
            _pending = null;
          });
          // Let PopScope publish the changed permission before popping.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) Navigator.of(context).pop();
          });
        }
      },
      child: Scaffold(
        appBar: AppBar(title: Text(i18n.t('editWordTitle'))),
        bottomNavigationBar: _actions(i18n),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(i18n.t('lexicon.editor.scope')),
                Visibility(
                  visible: _working,
                  child: const LinearProgressIndicator(),
                ),
                if (_draft?.conflicts.isNotEmpty ?? false)
                  _LexiconConflicts(
                    conflicts: _draft!.conflicts,
                    i18n: i18n,
                    accepted: _acceptConflicts,
                    useSource: _useSource,
                    onChoice: (index, value) => setState(() {
                      _useSource[index] = value;
                      _dirty = true;
                    }),
                    onChanged: _working || _pending != null || _acceptConflicts
                        ? null
                        : (_) => _resolveConflicts(),
                  ),
                if (_acceptConflicts)
                  TextButton(
                    key: const ValueKey('lexicon-conflict-reload'),
                    onPressed: _working || _pending != null ? null : _reload,
                    child: Text(i18n.t('lexicon.editor.reload')),
                  ),
                if (_form != null)
                  AbsorbPointer(
                    absorbing: !editable,
                    child: _form!.build(
                      i18n,
                      enabled: editable,
                      mediaEditor: state.supportsLexiconLocalMedia
                          ? _mediaEditor(i18n, editable)
                          : null,
                      onChanged: () => setState(() {
                        _dirty = true;
                        _pruneMediaDrafts();
                      }),
                      confirmRemoval: _confirmRemoval,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

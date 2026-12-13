import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../i18n/app_i18n.dart';
import '../../models/lexicon_overlay_v2.dart';
import '../../models/lexicon_value_draft_v2.dart';
import '../../state/app_state_provider.dart';

part 'lexicon_value_editor_children.dart';
part 'lexicon_value_editor_dialogs.dart';

class LexiconValueEditorPage extends ConsumerStatefulWidget {
  const LexiconValueEditorPage({
    super.key,
    required this.title,
    required this.initial,
    this.objectOnly = false,
    this.allowRemove = true,
    this.reservedKeys = const {},
  });
  final String title;
  final LexiconValueSlot initial;
  final bool objectOnly, allowRemove;
  final Set<String> reservedKeys;
  @override
  ConsumerState<LexiconValueEditorPage> createState() =>
      _LexiconValueEditorPageState();
}

class _LexiconValueEditorPageState
    extends ConsumerState<LexiconValueEditorPage> {
  late final LexiconValueDraftV2 _draft = LexiconValueDraftV2(
    widget.initial,
    objectOnly: widget.objectOnly,
    reservedKeys: widget.reservedKeys,
  );
  late final TextEditingController _scalar = TextEditingController(
    text: _scalarText(),
  );
  bool _dirty = false;
  String? _error;
  int _page = 0;
  int _typeEpoch = 0;
  static const _pageSize = 20;

  void _rebuild(VoidCallback change) => setState(change);

  String _scalarText() => switch (_draft.kind) {
    LexiconValueKind.text => _draft.slot.value as String,
    LexiconValueKind.number => '${_draft.slot.value}',
    _ => '',
  };
  @override
  void dispose() {
    _scalar.dispose();
    super.dispose();
  }

  void _apply() {
    try {
      if (_draft.kind == LexiconValueKind.text ||
          _draft.kind == LexiconValueKind.number) {
        _draft.scalar(_scalar.text);
      }
      final result = _draft.checked();
      setState(() => _dirty = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context, result);
      });
    } on FormatException {
      setState(() => _error = 'lexicon.value.invalid');
    }
  }

  Future<void> _changeType(LexiconValueKind? next, AppI18n i18n) async {
    if (next == null || next == _draft.kind) return;
    if (_draft.slot.exists && !await _confirm(i18n, changingType: true)) {
      if (mounted) setState(() => _typeEpoch++);
      return;
    }
    if (!mounted) return;
    setState(() {
      _draft.changeKind(next);
      _scalar.text = _scalarText();
      _dirty = true;
      _error = null;
      _page = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(ref.watch(appStateProvider).uiLanguage);
    final kind = _draft.kind;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirm(i18n, discard: true) && mounted) {
          setState(() => _dirty = false);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) Navigator.pop(context);
          });
        }
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: _body(i18n, kind),
        bottomNavigationBar: _footer(i18n),
      ),
    );
  }

  Widget _body(AppI18n i18n, LexiconValueKind kind) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 600),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(i18n.t('lexicon.value.scope')),
          const SizedBox(height: 16),
          DropdownButtonFormField<LexiconValueKind>(
            key: ValueKey('lexicon-value-type-${kind.name}-$_typeEpoch'),
            initialValue: kind,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: i18n.t('lexicon.value.type_label'),
              border: const OutlineInputBorder(),
            ),
            items: [
              for (final type in LexiconValueKind.values)
                if ((!widget.objectOnly ||
                        type == LexiconValueKind.object ||
                        type == LexiconValueKind.missing) &&
                    (widget.allowRemove || type != LexiconValueKind.missing))
                  DropdownMenuItem(
                    value: type,
                    child: Text(_kindLabel(i18n, type)),
                  ),
            ],
            onChanged: (next) => _changeType(next, i18n),
          ),
          const SizedBox(height: 16),
          if (kind == LexiconValueKind.text || kind == LexiconValueKind.number)
            TextField(
              key: const ValueKey('lexicon-value-scalar'),
              controller: _scalar,
              minLines: kind == LexiconValueKind.text ? 3 : 1,
              maxLines: kind == LexiconValueKind.text ? 8 : 1,
              decoration: InputDecoration(
                labelText: i18n.t('lexicon.value.value'),
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {
                _dirty = true;
                _error = null;
              }),
            ),
          if (kind == LexiconValueKind.boolean)
            SwitchListTile(
              key: const ValueKey('lexicon-value-boolean'),
              title: Text(i18n.t('lexicon.value.value')),
              value: _draft.slot.value as bool,
              onChanged: (value) => setState(() {
                _draft.slot = LexiconValueSlot(true, value);
                _dirty = true;
              }),
            ),
          if (kind == LexiconValueKind.object || kind == LexiconValueKind.list)
            _children(i18n),
          if (kind == LexiconValueKind.missing ||
              kind == LexiconValueKind.nullValue)
            Text(
              i18n.t(
                kind == LexiconValueKind.missing
                    ? 'lexicon.value.missing_note'
                    : 'lexicon.value.null_note',
              ),
            ),
        ],
      ),
    ),
  );

  Widget _footer(AppI18n i18n) => SafeArea(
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
              if (_error != null)
                Text(
                  i18n.t(_error!),
                  key: const ValueKey('lexicon-value-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              FilledButton(
                key: const ValueKey('lexicon-value-apply'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: _apply,
                child: Text(i18n.t('lexicon.value.apply')),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

String _kindLabel(AppI18n i18n, LexiconValueKind kind) => i18n.t(
  const {
    LexiconValueKind.missing: 'lexicon.value.type.missing',
    LexiconValueKind.text: 'lexicon.value.type.text',
    LexiconValueKind.number: 'lexicon.value.type.number',
    LexiconValueKind.boolean: 'lexicon.value.type.boolean',
    LexiconValueKind.list: 'lexicon.value.type.list',
    LexiconValueKind.object: 'lexicon.value.type.object',
    LexiconValueKind.nullValue: 'lexicon.value.type.null',
  }[kind]!,
);

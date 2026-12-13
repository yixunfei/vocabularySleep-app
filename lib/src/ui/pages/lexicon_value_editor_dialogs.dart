part of 'lexicon_value_editor_page.dart';

extension _ValueDialogs on _LexiconValueEditorPageState {
  Future<bool> _confirm(
    AppI18n i18n, {
    bool changingType = false,
    bool discard = false,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            i18n.t(
              discard
                  ? 'lexicon.editor.discard_title'
                  : changingType
                  ? 'lexicon.value.change_type'
                  : 'lexicon.editor.remove_title',
            ),
          ),
          content: Text(
            i18n.t(
              discard
                  ? 'lexicon.editor.discard_body'
                  : changingType
                  ? 'lexicon.value.change_type_body'
                  : 'lexicon.editor.remove_body',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(i18n.t('cancel')),
            ),
            TextButton(
              key: const ValueKey('lexicon-value-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                i18n.t(
                  discard
                      ? 'lexicon.editor.discard_confirm'
                      : 'lexicon.value.confirm',
                ),
              ),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _addOrRename(AppI18n i18n, {String? old}) async {
    final isObject = _draft.kind == LexiconValueKind.object;
    final name = TextEditingController(text: old ?? '');
    var kind = LexiconValueKind.text;
    String? error;
    try {
      await showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            scrollable: true,
            title: Text(
              i18n.t(
                old != null
                    ? 'lexicon.value.rename'
                    : isObject
                    ? 'lexicon.value.add_field'
                    : 'lexicon.value.add_item',
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isObject)
                  TextField(
                    key: const ValueKey('lexicon-value-key'),
                    controller: name,
                    decoration: InputDecoration(
                      labelText: i18n.t('lexicon.value.name'),
                      errorText: error,
                      errorMaxLines: 3,
                    ),
                  ),
                if (old == null)
                  DropdownButtonFormField<LexiconValueKind>(
                    key: const ValueKey('lexicon-value-new-type'),
                    initialValue: kind,
                    isExpanded: true,
                    items: [
                      for (final type in LexiconValueKind.values)
                        if (type != LexiconValueKind.missing)
                          DropdownMenuItem(
                            value: type,
                            child: Text(_kindLabel(i18n, type)),
                          ),
                    ],
                    onChanged: (value) => update(() => kind = value!),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(i18n.t('cancel')),
              ),
              TextButton(
                key: const ValueKey('lexicon-value-key-apply'),
                onPressed: () {
                  try {
                    if (old != null) {
                      _draft.renameField(old, name.text);
                    } else if (isObject) {
                      _draft.addField(name.text, kind);
                    } else {
                      _draft.addItem(kind);
                    }
                    _rebuild(() {
                      _dirty = true;
                      _error = null;
                    });
                    Navigator.pop(context);
                  } on FormatException {
                    update(() => error = i18n.t('lexicon.value.key_invalid'));
                  }
                },
                child: Text(i18n.t('lexicon.value.apply')),
              ),
            ],
          ),
        ),
      );
    } finally {
      WidgetsBinding.instance.addPostFrameCallback((_) => name.dispose());
    }
  }
}

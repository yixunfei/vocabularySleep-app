part of 'lexicon_editor_page.dart';

extension _LexiconRichFields on _LexiconForm {
  Widget _richFields(
    AppI18n i18n,
    bool enabled,
    VoidCallback onChanged,
    Widget? mediaEditor,
  ) => ExpansionTile(
    key: const ValueKey('lexicon-rich-fields'),
    title: Text(i18n.t('lexicon.rich.title')),
    children: [
      for (final key in _LexiconForm.richKeys) ...[
        _richTile(
          i18n.t(_richTitles[key]!),
          'lexicon-rich-$key',
          rich[key]!,
          enabled,
          onChanged,
          (value) => rich[key] = value,
        ),
        if (key == 'media' && mediaEditor != null) mediaEditor,
      ],
    ],
  );

  Widget _richTile(
    String title,
    String key,
    LexiconValueSlot initial,
    bool enabled,
    VoidCallback onChanged,
    ValueChanged<LexiconValueSlot> update, {
    bool objectOnly = false,
    bool allowRemove = true,
    Set<String> reservedKeys = const {},
  }) => Builder(
    builder: (context) => ListTile(
      key: ValueKey(key),
      title: Text(title),
      trailing: const Icon(Icons.chevron_right),
      enabled: enabled,
      onTap: !enabled
          ? null
          : () async {
              final result = await Navigator.push<LexiconValueSlot>(
                context,
                MaterialPageRoute(
                  builder: (_) => LexiconValueEditorPage(
                    title: title,
                    initial: initial,
                    objectOnly: objectOnly,
                    allowRemove: allowRemove,
                    reservedKeys: reservedKeys,
                  ),
                ),
              );
              if (_disposed || result == null) return;
              update(result);
              onChanged();
            },
    ),
  );
}

const _richTitles = {
  'pronunciations': 'lexicon.rich.pronunciations',
  'examples': 'lexicon.rich.examples',
  'forms': 'lexicon.rich.forms',
  'relations': 'lexicon.rich.relations',
  'media': 'lexicon.rich.media',
  'style': 'lexicon.rich.style',
  'extensions': 'lexicon.rich.extensions',
};

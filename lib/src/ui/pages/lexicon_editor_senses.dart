part of 'lexicon_editor_page.dart';

extension _LexiconSenseWidgets on _LexiconForm {
  Widget _senseCard(
    int index,
    AppI18n i18n,
    bool enabled,
    VoidCallback onChanged,
    Future<bool> Function() confirmRemoval,
  ) {
    final sense = senses[index];
    bool canRemove() =>
        senses.length > 1 &&
        senses.any(
          (item) => !identical(item, sense) && item.glosses.isNotEmpty,
        );
    return Card(
      key: ObjectKey(sense),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    i18n.t(
                      'lexicon.editor.sense',
                      params: {'number': '${index + 1}'},
                    ),
                  ),
                ),
                IconButton(
                  key: ValueKey('lexicon-remove-sense-$index'),
                  tooltip: i18n.t('lexicon.editor.remove_sense'),
                  onPressed: !enabled || !canRemove()
                      ? null
                      : () async {
                          if (await confirmRemoval() &&
                              !_disposed &&
                              senses.contains(sense) &&
                              canRemove()) {
                            senses.remove(sense);
                            // Dispose after the removed TextFields detach their listeners.
                            WidgetsBinding.instance.addPostFrameCallback(
                              (_) => sense.dispose(),
                            );
                            onChanged();
                          }
                        },
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            _LexiconForm._field(
              sense.pos,
              i18n.t('lexicon.editor.pos'),
              'lexicon-pos-$index',
              enabled,
              onChanged,
            ),
            for (var g = 0; g < sense.glosses.length; g++)
              _glossFields(
                sense,
                index,
                g,
                i18n,
                enabled,
                onChanged,
                confirmRemoval,
              ),
            _richTile(
              i18n.t('lexicon.rich.extensions'),
              'lexicon-sense-extra-$index',
              sense.extensions,
              enabled,
              onChanged,
              (value) => sense.extensions = value,
              objectOnly: true,
            ),
            TextButton.icon(
              key: ValueKey('lexicon-add-gloss-$index'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: !enabled
                  ? null
                  : () {
                      sense.glosses.add(
                        _GlossForm({
                          'language':
                              sense.glosses.firstOrNull?.language.text ?? 'zh',
                          'text': '',
                        }),
                      );
                      onChanged();
                    },
              icon: const Icon(Icons.add),
              label: Text(i18n.t('lexicon.editor.add_gloss')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _glossFields(
    _SenseForm sense,
    int index,
    int g,
    AppI18n i18n,
    bool enabled,
    VoidCallback onChanged,
    Future<bool> Function() confirmRemoval,
  ) {
    final gloss = sense.glosses[g];
    final total = senses.fold(0, (sum, item) => sum + item.glosses.length);
    return Column(
      key: ObjectKey(gloss),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _LexiconForm._field(
          gloss.language,
          i18n.t('lexicon.editor.language'),
          'lexicon-gloss-language-$index-$g',
          enabled,
          onChanged,
        ),
        _LexiconForm._field(
          gloss.text,
          i18n.t('lexicon.editor.gloss'),
          'lexicon-gloss-$index-$g',
          enabled,
          onChanged,
          multiline: true,
        ),
        _richTile(
          i18n.t('lexicon.rich.gloss_extra'),
          'lexicon-gloss-extra-$index-$g',
          LexiconValueSlot(true, gloss.extras),
          enabled,
          onChanged,
          (value) =>
              gloss.extras = Map<String, Object?>.from(value.value as Map),
          objectOnly: true,
          allowRemove: false,
          reservedKeys: const {'language', 'text'},
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            key: ValueKey('lexicon-remove-gloss-$index-$g'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: !enabled || total < 2
                ? null
                : () async {
                    if (await confirmRemoval() &&
                        !_disposed &&
                        sense.glosses.contains(gloss) &&
                        senses.fold(
                              0,
                              (sum, item) => sum + item.glosses.length,
                            ) >
                            1) {
                      sense.glosses.remove(gloss);
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => gloss.dispose(),
                      );
                      onChanged();
                    }
                  },
            icon: const Icon(Icons.remove_circle_outline),
            label: Text(i18n.t('lexicon.editor.remove_gloss')),
          ),
        ),
      ],
    );
  }
}

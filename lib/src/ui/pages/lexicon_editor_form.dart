part of 'lexicon_editor_page.dart';

class _LexiconForm {
  _LexiconForm(this.original)
    : lemma = TextEditingController(text: original.lemma),
      language = TextEditingController(text: original.language),
      senses = [for (final sense in original.senses) _SenseForm(sense! as Map)];

  final LexiconEntryV2 original;
  final TextEditingController lemma;
  final TextEditingController language;
  final List<_SenseForm> senses;
  bool _disposed = false;
  static const richKeys = [
    'pronunciations',
    'examples',
    'forms',
    'relations',
    'media',
    'style',
    'extensions',
  ];
  late final Map<String, LexiconValueSlot> rich = {
    for (final key in richKeys)
      key: LexiconValueSlot(original.data.containsKey(key), original.data[key]),
  };

  List<LexiconOverlayOp> operations(LexiconEntryV2 upstream) {
    final edited = LexiconEntryV2.fromJson({
      for (final entry in original.data.entries)
        if (!richKeys.contains(entry.key)) entry.key: entry.value,
      for (final key in richKeys)
        if (rich[key]!.exists) key: rich[key]!.value,
      'lemma': lemma.text == original.lemma
          ? original.lemma
          : lemma.text.trim(),
      'language': language.text == original.language
          ? original.language
          : language.text.trim(),
      'senses': [for (final sense in senses) sense.value],
    });
    // Re-express effective content against the current upstream. Reusing old
    // patches after a rebase can lose preserved ancestor/extension values.
    return LexiconOverlayV2.operationsAgainst(upstream, edited);
  }

  Widget build(
    AppI18n i18n, {
    required bool enabled,
    required VoidCallback onChanged,
    required Future<bool> Function() confirmRemoval,
    Widget? mediaEditor,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _field(
        lemma,
        i18n.t('lexicon.editor.lemma'),
        'lexicon-lemma',
        enabled,
        onChanged,
      ),
      _field(
        language,
        i18n.t('lexicon.editor.language'),
        'lexicon-language',
        enabled,
        onChanged,
      ),
      for (var index = 0; index < senses.length; index++)
        _senseCard(index, i18n, enabled, onChanged, confirmRemoval),
      _richFields(i18n, enabled, onChanged, mediaEditor),
      OutlinedButton.icon(
        key: const ValueKey('lexicon-add-sense'),
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
        onPressed: !enabled
            ? null
            : () {
                senses.add(
                  _SenseForm({
                    'glosses': [
                      {
                        'language':
                            senses
                                .firstOrNull
                                ?.glosses
                                .firstOrNull
                                ?.language
                                .text ??
                            'zh',
                        'text': '',
                      },
                    ],
                  }),
                );
                onChanged();
              },
        icon: const Icon(Icons.add),
        label: Text(i18n.t('lexicon.editor.add_sense')),
      ),
    ],
  );

  static Widget _field(
    TextEditingController controller,
    String label,
    String key,
    bool enabled,
    VoidCallback onChanged, {
    bool multiline = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: TextField(
      key: ValueKey(key),
      controller: controller,
      enabled: enabled,
      minLines: multiline ? 2 : 1,
      maxLines: multiline ? 6 : 1,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      onChanged: (_) => onChanged(),
    ),
  );

  void dispose() {
    _disposed = true;
    lemma.dispose();
    language.dispose();
    for (final sense in senses) {
      sense.dispose();
    }
  }
}

class _SenseForm {
  _SenseForm(this.original)
    : pos = TextEditingController(text: original['pos'] as String? ?? ''),
      glosses = [
        for (final g in original['glosses'] as List) _GlossForm(g as Map),
      ];
  final Map original;
  final TextEditingController pos;
  final List<_GlossForm> glosses;
  late LexiconValueSlot extensions = LexiconValueSlot(
    original.containsKey('extensions'),
    original['extensions'],
  );
  Map<String, Object?> get value => {
    for (final entry in original.entries)
      if (entry.key != 'extensions') entry.key as String: entry.value,
    if (extensions.exists) 'extensions': extensions.value,
    if (original.containsKey('pos') || pos.text.isNotEmpty) 'pos': pos.text,
    'glosses': [for (final gloss in glosses) gloss.value],
  };
  void dispose() {
    pos.dispose();
    for (final gloss in glosses) {
      gloss.dispose();
    }
  }
}

class _GlossForm {
  _GlossForm(this.original)
    : language = TextEditingController(text: original['language'] as String),
      text = TextEditingController(text: original['text'] as String);
  final Map original;
  final TextEditingController language;
  final TextEditingController text;
  late Map<String, Object?> extras = {
    for (final entry in original.entries)
      if (!{'language', 'text'}.contains(entry.key))
        entry.key as String: entry.value,
  };
  Map<String, Object?> get value => {
    ...extras,
    'language': language.text == original['language']
        ? original['language']
        : language.text.trim(),
    'text': text.text == original['text'] ? original['text'] : text.text.trim(),
  };
  void dispose() {
    language.dispose();
    text.dispose();
  }
}

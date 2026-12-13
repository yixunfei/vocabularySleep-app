part of 'lexicon_editor_page.dart';

class _LexiconConflicts extends StatelessWidget {
  const _LexiconConflicts({
    required this.conflicts,
    required this.i18n,
    required this.accepted,
    required this.onChanged,
    required this.useSource,
    required this.onChoice,
  });
  final List<LexiconOverlayConflict> conflicts;
  final AppI18n i18n;
  final bool accepted;
  final ValueChanged<bool>? onChanged;
  final List<bool> useSource;
  final void Function(int, bool) onChoice;

  String _value(LexiconValueSlot slot) => !slot.exists
      ? i18n.t('lexicon.editor.missing')
      : slot.value is String
      ? slot.value! as String
      : const JsonEncoder.withIndent('  ').convert(slot.value);

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(i18n.t('lexicon.editor.conflicts')),
          for (var index = 0; index < conflicts.length; index++)
            ExpansionTile(
              key: ValueKey('lexicon-conflict-panel-$index'),
              title: Text(conflicts[index].path.join(' / ')),
              children: [
                ListTile(
                  title: Text(i18n.t('lexicon.editor.source_value')),
                  subtitle: SelectableText(_value(conflicts[index].upstream)),
                ),
                ListTile(
                  title: Text(i18n.t('lexicon.editor.your_value')),
                  subtitle: SelectableText(_value(conflicts[index].user)),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: DropdownButtonFormField<bool>(
                    key: ValueKey('lexicon-conflict-choice-$index'),
                    initialValue: useSource[index],
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: i18n.t('lexicon.editor.conflict_choice'),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: false,
                        child: Text(i18n.t('lexicon.editor.keep_yours')),
                      ),
                      DropdownMenuItem(
                        value: true,
                        child: Text(i18n.t('lexicon.editor.use_source')),
                      ),
                    ],
                    onChanged: onChanged == null
                        ? null
                        : (value) => onChoice(index, value!),
                  ),
                ),
              ],
            ),
          CheckboxListTile(
            key: const ValueKey('lexicon-accept-conflicts'),
            contentPadding: EdgeInsets.zero,
            title: Text(i18n.t('lexicon.editor.accept_conflicts')),
            value: accepted,
            onChanged: onChanged == null ? null : (value) => onChanged!(value!),
          ),
        ],
      ),
    ),
  );
}

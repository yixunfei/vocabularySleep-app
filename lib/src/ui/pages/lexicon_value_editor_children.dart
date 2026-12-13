part of 'lexicon_value_editor_page.dart';

extension _ValueChildren on _LexiconValueEditorPageState {
  Widget _children(AppI18n i18n) {
    final raw = _draft.slot.value;
    final entries = raw is Map
        ? raw.entries.map((e) => (e.key as Object, e.value)).toList()
        : [
            for (var i = 0; i < (raw as List).length; i++)
              (i as Object, raw[i]),
          ];
    final pages =
        ((entries.length + _LexiconValueEditorPageState._pageSize - 1) ~/
                _LexiconValueEditorPageState._pageSize)
            .clamp(1, 1000000000);
    final page = _page.clamp(0, pages - 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entry
            in entries
                .skip(page * _LexiconValueEditorPageState._pageSize)
                .take(_LexiconValueEditorPageState._pageSize))
          _childCard(entry, raw is Map, entries.length, i18n),
        if (pages > 1) _pager(i18n, page, pages),
        OutlinedButton.icon(
          key: const ValueKey('lexicon-value-add'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
          onPressed: () => _addOrRename(i18n),
          icon: const Icon(Icons.add),
          label: Text(
            i18n.t(
              raw is Map ? 'lexicon.value.add_field' : 'lexicon.value.add_item',
            ),
          ),
        ),
      ],
    );
  }

  Widget _childCard(
    (Object, Object?) entry,
    bool isObject,
    int length,
    AppI18n i18n,
  ) => Card(
    child: Column(
      children: [
        ListTile(
          key: ValueKey('lexicon-value-child-${entry.$1}'),
          title: Text(
            isObject
                ? '${entry.$1}'
                : i18n.t(
                    'lexicon.value.item',
                    params: {'number': (entry.$1 as int) + 1},
                  ),
          ),
          subtitle: Text(
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            _valuePreview(i18n, entry.$2),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _editChild(entry.$1, entry.$2, i18n),
        ),
        Wrap(
          alignment: WrapAlignment.end,
          children: [
            if (isObject)
              IconButton(
                key: ValueKey('lexicon-value-rename-${entry.$1}'),
                tooltip: i18n.t('lexicon.value.rename'),
                onPressed: () => _addOrRename(i18n, old: entry.$1 as String),
                icon: const Icon(Icons.edit_outlined),
              ),
            if (!isObject) ...[
              IconButton(
                key: ValueKey('lexicon-value-up-${entry.$1}'),
                tooltip: i18n.t('lexicon.value.up'),
                onPressed: entry.$1 == 0
                    ? null
                    : () => _rebuild(() {
                        _draft.move(entry.$1 as int, (entry.$1 as int) - 1);
                        _dirty = true;
                      }),
                icon: const Icon(Icons.arrow_upward),
              ),
              IconButton(
                key: ValueKey('lexicon-value-down-${entry.$1}'),
                tooltip: i18n.t('lexicon.value.down'),
                onPressed: entry.$1 == length - 1
                    ? null
                    : () => _rebuild(() {
                        _draft.move(entry.$1 as int, (entry.$1 as int) + 1);
                        _dirty = true;
                      }),
                icon: const Icon(Icons.arrow_downward),
              ),
            ],
            IconButton(
              key: ValueKey('lexicon-value-remove-${entry.$1}'),
              tooltip: i18n.t('lexicon.editor.remove'),
              onPressed: () async {
                if (await _confirm(i18n) && mounted) {
                  _rebuild(() {
                    _draft.child(entry.$1, LexiconValueSlot(false, null));
                    _dirty = true;
                  });
                }
              },
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _pager(AppI18n i18n, int page, int pages) => Row(
    children: [
      IconButton(
        key: const ValueKey('lexicon-value-previous'),
        tooltip: i18n.t('lexicon.value.previous'),
        onPressed: page == 0 ? null : () => _rebuild(() => _page = page - 1),
        icon: const Icon(Icons.chevron_left),
      ),
      Expanded(
        child: Text(
          i18n.t(
            'lexicon.value.page',
            params: {'page': page + 1, 'total': pages},
          ),
          textAlign: TextAlign.center,
        ),
      ),
      IconButton(
        key: const ValueKey('lexicon-value-next'),
        tooltip: i18n.t('lexicon.value.next'),
        onPressed: page == pages - 1
            ? null
            : () => _rebuild(() => _page = page + 1),
        icon: const Icon(Icons.chevron_right),
      ),
    ],
  );

  Future<void> _editChild(Object key, Object? value, AppI18n i18n) async {
    final result = await Navigator.push<LexiconValueSlot>(
      context,
      MaterialPageRoute(
        builder: (_) => LexiconValueEditorPage(
          title: key is String
              ? key
              : i18n.t(
                  'lexicon.value.item',
                  params: {'number': (key as int) + 1},
                ),
          initial: LexiconValueSlot(true, value),
        ),
      ),
    );
    if (!mounted || result == null) return;
    _rebuild(() {
      _draft.child(key, result);
      _dirty = true;
      _error = null;
    });
  }
}

String _valuePreview(AppI18n i18n, Object? value, [int depth = 0]) {
  if (value is String) return String.fromCharCodes(value.runes.take(96));
  if (value is num) return '$value';
  if (value is bool) {
    return i18n.t(value ? 'lexicon.value.on' : 'lexicon.value.off');
  }
  if (value == null) return _kindLabel(i18n, LexiconValueKind.nullValue);
  final children = value is Map ? value.values : value as List;
  if (depth >= 2 || children.isEmpty) {
    return _kindLabel(
      i18n,
      value is Map ? LexiconValueKind.object : LexiconValueKind.list,
    );
  }
  return children
      .take(2)
      .map((v) => _valuePreview(i18n, v, depth + 1))
      .join(' · ');
}

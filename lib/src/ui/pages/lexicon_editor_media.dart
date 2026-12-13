part of 'lexicon_editor_page.dart';

extension _LexiconEditorMedia on _LexiconEditorPageState {
  List<Object?>? get _attachmentRows {
    final slot = _form!.rich['media']!;
    final value = slot.value;
    if (!slot.exists) return [];
    return value is List ? value.cast<Object?>() : null;
  }

  void _disposeDraft(LexiconLocalMediaDraftV2 draft) {
    unawaited(
      draft.dispose().catchError((Object error, StackTrace stack) {
        AppLogService.instance.e(
          'lexicon',
          'Could not release media draft',
          error: error,
          stackTrace: stack,
        );
      }),
    );
  }

  void _releaseMediaDrafts() {
    for (final draft in _mediaDrafts.values) {
      _disposeDraft(draft);
    }
    _mediaDrafts.clear();
  }

  void _pruneMediaDrafts() {
    final rows = _attachmentRows;
    final extensions = _form!.rich['extensions']?.value;
    final retained = LexiconLocalMediaReferenceV2.references({
      'media': rows,
      'extensions': extensions,
    }).map((row) => row['source']).toSet();
    for (final key in _mediaDrafts.keys.toList()) {
      if (!retained.contains(key)) _disposeDraft(_mediaDrafts.remove(key)!);
    }
  }

  Future<void> _pickLocalMedia(AppI18n i18n, {int? replace}) async {
    final rows = _attachmentRows;
    if (_working || rows == null) return;
    _updateMediaEditor(() {
      _working = true;
      _mediaError = null;
    });
    try {
      final selection = await FilePicker.platform.pickFiles(
        dialogTitle: i18n.t('lexicon.local_media.choose'),
        type: FileType.custom,
        allowedExtensions: LexiconLocalMediaReferenceV2.extensions,
        withData: false,
        lockParentWindow: true,
      );
      if (selection == null || !mounted) return;
      final file = selection.files.single;
      if (file.path == null) {
        throw const FormatException('Missing local media path');
      }
      final draft = await LexiconLocalMediaDraftV2.stage(file.path!, file.name);
      if (!mounted) {
        _disposeDraft(draft);
        return;
      }
      _updateMediaEditor(() {
        if (replace == null) {
          rows.add(draft.reference);
        } else {
          rows[replace] = draft.reference;
        }
        final source = draft.reference['source']! as String;
        final previous = _mediaDrafts[source];
        _mediaDrafts[source] = draft;
        if (previous != null) _disposeDraft(previous);
        _setAttachments(rows);
      });
    } catch (error, stack) {
      AppLogService.instance.e(
        'lexicon',
        'Local media selection failed',
        error: error,
        stackTrace: stack,
      );
      if (mounted) {
        _updateMediaEditor(() => _mediaError = 'lexicon.local_media.failed');
      }
    } finally {
      if (mounted) _updateMediaEditor(() => _working = false);
    }
  }

  void _setAttachments(List<Object?> rows) {
    _form!.rich['media'] = LexiconValueSlot(true, rows);
    _dirty = true;
    _pruneMediaDrafts();
  }

  Widget _mediaEditor(AppI18n i18n, bool enabled) {
    final rows = _attachmentRows;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (rows == null)
            Text(i18n.t('lexicon.local_media.list_required'))
          else ...[
            if (_mediaError != null)
              Text(
                i18n.t(_mediaError!),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (_mediaDrafts.isNotEmpty)
              LexiconPackageMediaPreview(
                i18n: i18n,
                attachments: [
                  for (final draft in _mediaDrafts.values)
                    LexiconPackageMediaItemV2.verified(
                      type: WordFieldMediaType.values.byName(draft.media.type),
                      source: draft.path,
                      label: draft.label,
                      mimeType: draft.media.mime,
                    ),
                ],
              ),
            for (var index = 0; index < rows.length; index++)
              if (rows[index] case final Map row
                  when LexiconLocalMediaReferenceV2.matches(row))
                _mediaRow(i18n, enabled, rows, row, index),
            OutlinedButton.icon(
              key: const ValueKey('lexicon-add-local-media'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: enabled ? () => _pickLocalMedia(i18n) : null,
              icon: const Icon(Icons.attach_file),
              label: Text(i18n.t('lexicon.local_media.choose')),
            ),
          ],
        ],
      ),
    );
  }

  Widget _mediaRow(
    AppI18n i18n,
    bool enabled,
    List<Object?> rows,
    Map row,
    int index,
  ) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(
      '${row['label'] ?? row['mimeType'] ?? ''}',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: ValueKey('lexicon-replace-local-media-$index'),
          tooltip: i18n.t('lexicon.local_media.replace'),
          onPressed: enabled
              ? () => _pickLocalMedia(i18n, replace: index)
              : null,
          icon: const Icon(Icons.swap_horiz),
        ),
        IconButton(
          key: ValueKey('lexicon-remove-local-media-$index'),
          tooltip: i18n.t('lexicon.editor.remove'),
          onPressed: enabled
              ? () => _updateMediaEditor(
                  () => _setAttachments(rows..removeAt(index)),
                )
              : null,
          icon: const Icon(Icons.close),
        ),
      ],
    ),
  );
}

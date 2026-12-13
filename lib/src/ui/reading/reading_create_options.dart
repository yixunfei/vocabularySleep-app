import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/reading_draft.dart';
import '../../models/study_sense_snapshot.dart';
import '../../services/learning/reading_generation.dart';
import 'reading_labels.dart';

class ReadingCreateOptions extends StatelessWidget {
  const ReadingCreateOptions({
    super.key,
    required this.i18n,
    required this.draft,
    required this.enabled,
    required this.onChange,
  });

  final AppI18n i18n;
  final ReadingDraft draft;
  final bool enabled;
  final ValueChanged<ReadingDraft> onChange;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (draft.targets.any((target) => target.language == 'und'))
        _option(
          'reading.create.language',
          draft.language,
          AppI18n.supportedLanguages,
          i18n.languageName,
          (value) =>
              onChange(draft.copyWith(language: value, preview: draft.preview)),
        ),
      _option(
        'reading.create.genre',
        draft.genre,
        ReadingGenre.values,
        (value) => readingGenreLabel(i18n, value),
        (value) =>
            onChange(draft.copyWith(genre: value, preview: draft.preview)),
      ),
      _option(
        'reading.create.level',
        draft.level,
        ReadingLevel.values,
        (value) => _level(i18n, value),
        (value) =>
            onChange(draft.copyWith(level: value, preview: draft.preview)),
      ),
      _option(
        'reading.create.choose_topic',
        draft.topicPreset,
        ReadingTopicPreset.values,
        (value) => _topic(i18n, value),
        (value) => onChange(
          draft.copyWith(topicPreset: value, preview: draft.preview),
        ),
      ),
      if (draft.topicPreset == ReadingTopicPreset.custom)
        TextFormField(
          initialValue: draft.topic,
          maxLength: 160,
          enabled: enabled,
          decoration: InputDecoration(
            labelText: i18n.t('reading.create.topic'),
          ),
          onChanged: (value) => onChange(
            draft.copyWith(
              topic: clipStudyText(value, 160),
              preview: draft.preview,
            ),
          ),
        ),
      ExpansionTile(
        key: const PageStorageKey('reading-create-more-settings'),
        tilePadding: EdgeInsets.zero,
        title: Text(i18n.t('reading.create.more_settings')),
        children: [
          _option(
            'reading.create.choose_translation_language',
            draft.translationLanguage,
            [
              '',
              ...AppI18n.supportedLanguages,
              if (draft.translationLanguage.isNotEmpty &&
                  !AppI18n.supportedLanguages.contains(
                    draft.translationLanguage,
                  ))
                draft.translationLanguage,
            ],
            (value) => value.isEmpty
                ? i18n.t('reading.create.follow_interface_language')
                : readingLanguageLabel(i18n, value),
            (value) => onChange(
              draft.copyWith(
                translationLanguage: value,
                preview: draft.preview,
              ),
            ),
          ),
          _option(
            'reading.create.length',
            draft.length,
            ReadingLength.values,
            (value) => _length(i18n, value),
            (value) =>
                onChange(draft.copyWith(length: value, preview: draft.preview)),
          ),
        ],
      ),
    ],
  );

  Widget _option<T>(
    String label,
    T selected,
    List<T> values,
    String Function(T) text,
    ValueChanged<T> select,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: InputDecorator(
      decoration: InputDecoration(labelText: i18n.t(label)),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          isExpanded: true,
          itemHeight: null,
          value: selected,
          items: [
            for (final value in values)
              DropdownMenuItem(value: value, child: Text(text(value))),
          ],
          onChanged: enabled
              ? (value) {
                  if (value != null) select(value);
                }
              : null,
        ),
      ),
    ),
  );
}

Future<bool?> confirmReadingGeneration(
  BuildContext context,
  AppI18n i18n,
  ReadingGeneration generation, {
  required String? service,
  required String? endpoint,
}) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(i18n.t('reading.create.preview')),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(service ?? i18n.t('reading.create.local')),
          if (endpoint != null) Text(endpoint),
          Text(readingLanguageLabel(i18n, generation.language)),
          Text(readingTranslationLabel(i18n, generation.translationLanguage)),
          if (service == null)
            Text(i18n.t('reading.create.local_translation_availability')),
          Text(
            [
              readingGenreLabel(i18n, generation.genre),
              _level(i18n, generation.level),
              _length(i18n, generation.length),
            ].join(' · '),
          ),
          if (generation.topic.isNotEmpty)
            Text(
              generation.topicPreset == ReadingTopicPreset.custom
                  ? generation.topic
                  : _topic(i18n, generation.topicPreset),
            ),
          const SizedBox(height: 8),
          for (final target in generation.targets)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('${target.word}\n${target.meaning}'),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: Text(i18n.t('ai.cancel')),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(true),
        child: Text(i18n.t('reading.create.generate')),
      ),
    ],
  ),
);

String _level(AppI18n i18n, ReadingLevel level) => i18n.t(switch (level) {
  ReadingLevel.basic => 'reading.create.basic',
  ReadingLevel.advanced => 'reading.create.advanced',
});

String _length(AppI18n i18n, ReadingLength length) => i18n.t(switch (length) {
  ReadingLength.brief => 'reading.create.brief',
  ReadingLength.standard => 'reading.create.standard',
});

String _topic(AppI18n i18n, ReadingTopicPreset topic) => i18n.t(switch (topic) {
  ReadingTopicPreset.custom => 'reading.create.topic_custom',
  ReadingTopicPreset.daily => 'reading.create.topic_daily',
  ReadingTopicPreset.travel => 'reading.create.topic_travel',
  ReadingTopicPreset.campus => 'reading.create.topic_campus',
});

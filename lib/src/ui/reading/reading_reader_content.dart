import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/reading_material.dart';
import '../../models/reading_progress.dart';
import '../../services/learning/reading_word_context.dart';
import 'reading_story_retell.dart';
import 'reading_word_recall.dart';
import 'reading_word_sheet.dart';

final _readingLanguageTag = RegExp(
  r'^([a-z]{2,8})(?:-([a-z]{4}))?(?:-([a-z]{2}|[0-9]{3}))?(?:-|$)',
  caseSensitive: false,
);

Locale? _readingLocale(String language) {
  final match = _readingLanguageTag.firstMatch(language);
  final primary = match?.group(1)?.toLowerCase();
  if (match == null || primary == null || primary == 'und') return null;
  final script = match.group(2);
  return Locale.fromSubtags(
    languageCode: primary,
    scriptCode: script == null
        ? null
        : '${script[0].toUpperCase()}${script.substring(1).toLowerCase()}',
    countryCode: match.group(3)?.toUpperCase(),
  );
}

class ReadingReaderContent extends StatelessWidget {
  const ReadingReaderContent({
    super.key,
    required this.i18n,
    required this.material,
    required this.progress,
    required this.highlight,
    required this.anchors,
    required this.onChange,
    required this.onToggleUnfamiliar,
    required this.onEvidence,
    required this.onSpeak,
  });

  final AppI18n i18n;
  final ReadingMaterial material;
  final ReadingProgress progress;
  final bool highlight;
  final List<GlobalKey> anchors;
  final ValueChanged<ReadingProgress> onChange;
  final ValueChanged<int> onToggleUnfamiliar;
  final ValueChanged<int> onEvidence;
  final ValueChanged<String> onSpeak;

  Widget _paragraph(
    BuildContext context,
    int index,
    ReadingParagraph paragraph,
  ) {
    final paragraphNumber = index + 1;
    final translated = progress.translations.contains(index);
    return Padding(
      key: anchors[index],
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ParagraphText(
            paragraph: paragraph,
            highlight: highlight,
            locale: _readingLocale(material.language),
            onTarget: (spanIndex) => _showWord(
              context,
              paragraph.spans[spanIndex].target!,
              readingWordContextAt(paragraph, spanIndex),
            ),
          ),
          TextButton.icon(
            onPressed: () => onSpeak(paragraph.text),
            icon: const Icon(Icons.volume_up_outlined),
            label: Text(
              i18n.t('reading.reader.speak'),
              semanticsLabel: i18n.t(
                'reading.reader.speak_at',
                params: {'paragraph': paragraphNumber},
              ),
            ),
          ),
          if (paragraph.translation?.trim().isNotEmpty == true) ...[
            TextButton(
              onPressed: () => onChange(
                progress.copyWith(
                  translations: _toggle(progress.translations, index),
                ),
              ),
              child: Text(
                i18n.t(
                  translated
                      ? 'reading.reader.hide_translation'
                      : 'reading.reader.show_translation',
                ),
                semanticsLabel: i18n.t(
                  translated
                      ? 'reading.reader.hide_translation_at'
                      : 'reading.reader.show_translation_at',
                  params: {'paragraph': paragraphNumber},
                ),
              ),
            ),
            if (translated)
              SelectableText.rich(
                TextSpan(
                  text: paragraph.translation,
                  locale: material.translationLanguage == null
                      ? null
                      : _readingLocale(material.translationLanguage!),
                ),
              ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (index, paragraph) in material.paragraphs.indexed)
        _paragraph(context, index, paragraph),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text(i18n.t('reading.reader.targets')),
        children: [
          for (final (index, target) in material.targets.indexed)
            ListTile(
              title: Text(target.word),
              subtitle: Text([target.meaning, ?target.sourceName].join('\n')),
              trailing: progress.unfamiliar.contains(index)
                  ? const Icon(Icons.bookmark)
                  : null,
              onTap: () => _showWord(
                context,
                index,
                firstReadingWordContext(material, index),
              ),
            ),
        ],
      ),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text(i18n.t('reading.reader.check')),
        children: [
          if (material.questions.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(i18n.t('reading.reader.no_questions')),
            ),
          for (final (index, question) in material.questions.indexed)
            ListTile(
              title: Text(question.prompt),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (progress.answers.contains(index))
                    SelectableText(question.answer),
                  Wrap(
                    children: [
                      TextButton(
                        onPressed: () => onChange(
                          progress.copyWith(
                            answers: _toggle(progress.answers, index),
                          ),
                        ),
                        child: Text(
                          i18n.t(
                            progress.answers.contains(index)
                                ? 'reading.reader.hide_answer'
                                : 'ai.usage.reveal',
                          ),
                        ),
                      ),
                      if (progress.answers.contains(index))
                        for (final paragraph in question.evidenceParagraphs)
                          TextButton(
                            style: const ButtonStyle(
                              tapTargetSize: MaterialTapTargetSize.padded,
                              visualDensity: VisualDensity.standard,
                            ),
                            onPressed: () => onEvidence(paragraph),
                            child: Text(
                              question.hasMultipleEvidence
                                  ? i18n.t(
                                      'reading.reader.evidence_at',
                                      params: {'paragraph': paragraph + 1},
                                    )
                                  : i18n.t('reading.reader.evidence'),
                            ),
                          ),
                    ],
                  ),
                ],
              ),
            ),
          if (material.genre == ReadingGenre.story)
            ReadingStoryRetell(
              i18n: i18n,
              material: material,
              locale: _readingLocale(material.language),
            ),
          for (var index = 0; index < material.targets.length; index++)
            ReadingWordRecall(
              i18n: i18n,
              material: material,
              targetIndex: index,
              locale: _readingLocale(material.language),
            ),
        ],
      ),
    ],
  );

  Future<void> _showWord(
    BuildContext context,
    int index,
    ReadingWordContext? excerpt,
  ) async {
    final confirmed = await showReadingWordSheet(
      context,
      i18n: i18n,
      target: material.targets[index],
      source: material.source,
      excerpt: excerpt,
      locale: _readingLocale(material.language),
      marked: progress.unfamiliar.contains(index),
    );
    if (context.mounted && confirmed == true) {
      onToggleUnfamiliar(index);
    }
  }

  Set<int> _toggle(Set<int> values, int index) => {
    for (final value in values)
      if (value != index) value,
    if (!values.contains(index)) index,
  };
}

class _ParagraphText extends StatefulWidget {
  const _ParagraphText({
    required this.paragraph,
    required this.highlight,
    required this.locale,
    required this.onTarget,
  });
  final ReadingParagraph paragraph;
  final bool highlight;
  final Locale? locale;
  final ValueChanged<int> onTarget;

  @override
  State<_ParagraphText> createState() => _ParagraphTextState();
}

class _ParagraphTextState extends State<_ParagraphText> {
  final _gestures = <int, TapGestureRecognizer>{};

  @override
  void dispose() {
    for (final gesture in _gestures.values) {
      gesture.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SelectableText.rich(
      TextSpan(
        locale: widget.locale,
        style: theme.textTheme.bodyLarge?.copyWith(height: 1.65),
        children: [
          for (final (index, span) in widget.paragraph.spans.indexed)
            TextSpan(
              text: span.text,
              style: span.target != null && widget.highlight
                  ? TextStyle(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    )
                  : null,
              recognizer: span.target == null
                  ? null
                  : (_gestures.putIfAbsent(index, TapGestureRecognizer.new)
                      ..onTap = () => widget.onTarget(index)),
            ),
        ],
      ),
    );
  }
}

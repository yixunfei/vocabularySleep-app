import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/reading_material.dart';
import '../../models/study_sense_snapshot.dart';
import '../../services/learning/reading_word_context.dart';
import 'reading_labels.dart';

Future<bool?> showReadingWordSheet(
  BuildContext context, {
  required AppI18n i18n,
  required StudySenseSnapshot target,
  required ReadingMaterialSource source,
  required ReadingWordContext? excerpt,
  required Locale? locale,
  required bool marked,
}) => showModalBottomSheet<bool>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  constraints: const BoxConstraints(maxWidth: 600),
  builder: (context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (excerpt case final value?
                        when value.form != target.word)
                      SelectableText.rich(
                        TextSpan(text: value.form, locale: locale),
                      ),
                    SelectableText.rich(
                      TextSpan(text: target.word, locale: locale),
                      style: theme.textTheme.titleLarge,
                    ),
                    SelectableText(target.meaning),
                    if (target.sourceName case final sourceName?)
                      SelectableText(sourceName),
                    Text(readingSourceLabel(i18n, source)),
                    if (excerpt case final value?
                        when value.before.isNotEmpty ||
                            value.after.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        i18n.t('reading.reader.passage_sentence'),
                        style: theme.textTheme.labelLarge,
                      ),
                      const SizedBox(height: 4),
                      SelectableText.rich(
                        TextSpan(
                          locale: locale,
                          children: [
                            TextSpan(text: value.before),
                            TextSpan(
                              text: value.form,
                              style: TextStyle(
                                color: theme.colorScheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            TextSpan(text: value.after),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            TextButton.icon(
              style: const ButtonStyle(
                tapTargetSize: MaterialTapTargetSize.padded,
                visualDensity: VisualDensity.standard,
              ),
              onPressed: () => Navigator.of(context).pop(true),
              icon: Icon(
                marked
                    ? Icons.bookmark_remove_outlined
                    : Icons.bookmark_add_outlined,
              ),
              label: Text(
                i18n.t(
                  marked ? 'reading.reader.unmark' : 'reading.reader.mark',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  },
);

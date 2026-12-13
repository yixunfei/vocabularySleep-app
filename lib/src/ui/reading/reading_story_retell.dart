import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/reading_material.dart';
import 'reading_recall_sheet.dart';

class ReadingStoryRetell extends StatelessWidget {
  const ReadingStoryRetell({
    super.key,
    required this.i18n,
    required this.material,
    required this.locale,
  });

  final AppI18n i18n;
  final ReadingMaterial material;
  final Locale? locale;

  @override
  Widget build(BuildContext context) {
    final covered = material.coveredTargets;
    if (covered.isEmpty) return const SizedBox.shrink();
    final cues = [
      for (final (index, target) in material.targets.indexed)
        if (covered.contains(index)) target.word,
    ];
    return ListTile(
      minTileHeight: 48,
      title: Text(i18n.t('reading.reader.retell_story')),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => showReadingRecallSheet(
        context,
        builder: (context) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            i18n.t('reading.reader.retell_story'),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(i18n.t('reading.reader.retell_prompt')),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final word in cues)
                              Chip(
                                label: Text.rich(
                                  TextSpan(text: word, locale: locale),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                TextButton(
                  style: const ButtonStyle(
                    tapTargetSize: MaterialTapTargetSize.padded,
                    visualDensity: VisualDensity.standard,
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(i18n.t('reading.reader.back_to_story')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

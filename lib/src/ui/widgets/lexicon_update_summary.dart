import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/lexicon_book_update_preview_v2.dart';
import '../../models/lexicon_book_update_v2.dart';

class LexiconUpdateSummary extends StatelessWidget {
  const LexiconUpdateSummary({
    super.key,
    required this.i18n,
    required this.preview,
    this.result,
  });
  final AppI18n i18n;
  final LexiconBookUpdatePreviewV2 preview;
  final LexiconBookUpdateV2? result;

  @override
  Widget build(BuildContext context) {
    final values = [
      (
        'lexicon.update.total',
        result == null ? preview.itemCount : result!.added + result!.reused,
      ),
      ('lexicon.update.added', result?.added ?? preview.added),
      ('lexicon.update.reused', result?.reused ?? preview.reused),
      ('lexicon.update.retired', result?.retired ?? preview.retired),
      (
        'lexicon.update.reactivated',
        result?.reactivated ?? preview.reactivated,
      ),
      if (result == null) ('lexicon.update.changed', preview.changed),
      ('lexicon.update.conflicts', result?.conflicts ?? preview.conflicts),
    ];
    return Card(
      key: const ValueKey('lexicon-update-summary'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            for (final (label, count) in values)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: Text(i18n.t(label))),
                    const SizedBox(width: 16),
                    Text('$count', key: ValueKey(label)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

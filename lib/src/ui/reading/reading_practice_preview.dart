import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/study_sense_snapshot.dart';
import '../../models/word_entry.dart';
import 'reading_labels.dart';

typedef ReadingPracticeEntry = ({
  WordEntry entry,
  List<StudySenseSnapshot> senses,
});

typedef ReadingPracticeRange = ({
  String? originalSessionTitle,
  List<ReadingPracticeEntry> entries,
});

class ReadingPracticePreview extends StatefulWidget {
  const ReadingPracticePreview({
    super.key,
    required this.i18n,
    required this.ranges,
    required this.unavailable,
  });

  final AppI18n i18n;
  final List<ReadingPracticeRange> ranges;
  final List<StudySenseSnapshot> unavailable;

  @override
  State<ReadingPracticePreview> createState() => _ReadingPracticePreviewState();
}

class _ReadingPracticePreviewState extends State<ReadingPracticePreview> {
  late int? _selected = widget.ranges.length == 1 ? 0 : null;

  @override
  Widget build(BuildContext context) {
    final i18n = widget.i18n;
    final ranges = widget.ranges;
    final selected = _selected == null ? null : ranges[_selected!];
    final choose = ranges.length > 1;
    final shared = ranges.any(
      (range) => range.entries.any((word) => word.senses.length > 1),
    );
    return AlertDialog(
      title: Text(
        choose && selected == null
            ? i18n.t('reading.practice.choose_source')
            : i18n.t(
                'reading.practice.preview',
                params: {'count': selected?.entries.length ?? 0},
              ),
      ),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (choose) Text(i18n.t('reading.practice.choose_source_help')),
            if (shared) Text(i18n.t('reading.practice.shared_source')),
            if (choose)
              _rangeChoices(i18n, ranges)
            else if (selected != null)
              ..._senseLabels(selected),
            if (widget.unavailable.isNotEmpty) ...[
              Text(i18n.t('reading.practice.unavailable')),
              for (final target in widget.unavailable)
                Text(readingTargetLabel(target)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(i18n.t('ai.cancel')),
        ),
        FilledButton(
          onPressed: selected == null
              ? null
              : () => Navigator.of(context).pop(selected),
          child: Text(i18n.t('ai.usage.open_practice')),
        ),
      ],
    );
  }

  Widget _rangeChoices(AppI18n i18n, List<ReadingPracticeRange> ranges) {
    var originalIndex = 0;
    return RadioGroup<int>(
      groupValue: _selected,
      onChanged: (value) => setState(() => _selected = value),
      child: Column(
        children: [
          for (final (index, range) in ranges.indexed)
            RadioListTile<int>(
              contentPadding: EdgeInsets.zero,
              value: index,
              title: Text(
                i18n.t(
                  'reading.create.scope_count',
                  params: {
                    'scope': range.originalSessionTitle == null
                        ? i18n.t('reading.practice.source_current')
                        : _originalLabel(i18n, range, ++originalIndex),
                    'count': range.entries.length,
                  },
                ),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _senseLabels(range),
              ),
            ),
        ],
      ),
    );
  }

  String _originalLabel(AppI18n i18n, ReadingPracticeRange range, int index) {
    final label = i18n.t(
      'reading.practice.source_fixed',
      params: {'index': index},
    );
    final title = range.originalSessionTitle!;
    return title.isEmpty ? label : [label, title].join(' · ');
  }

  List<Text> _senseLabels(ReadingPracticeRange range) => [
    for (final group in range.entries)
      for (final target in group.senses) Text(readingTargetLabel(target)),
  ];
}

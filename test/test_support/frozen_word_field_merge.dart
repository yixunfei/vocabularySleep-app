import 'package:vocabulary_sleep_app/src/models/word_field.dart';

// Frozen pre-567 collection/record pipeline. Normalization helpers are unchanged.
const List<String> _frozenLegacyOrder = <String>[
  'meaning',
  'meanings_zh',
  'pronunciations',
  'parts_of_speech',
  'examples',
  'collocations',
  'phrases',
  'usage',
  'confusions',
  'synonyms',
  'antonyms',
  'related',
  'derived',
  'similar_words',
  'etymology',
  'roots',
  'affixes',
  'morphology',
  'variations',
  'frequency_rank',
  'tags',
  'media',
  'memory',
  'culture',
  'story',
];

WordFieldValue _frozenMergeFieldValues(
  WordFieldValue base,
  WordFieldValue next,
) {
  return next;
}

List<String> _frozenMergeFieldTags(List<String> base, List<String> next) {
  final merged = <String>[];
  for (final tag in <String>[...base, ...next]) {
    final normalized = tag.trim();
    if (normalized.isEmpty || merged.contains(normalized)) {
      continue;
    }
    merged.add(normalized);
  }
  return merged;
}

List<WordFieldMediaItem> _frozenMergeFieldMedia(
  List<WordFieldMediaItem> base,
  List<WordFieldMediaItem> next,
) {
  final merged = <WordFieldMediaItem>[];
  final keys = <String>{};
  for (final item in <WordFieldMediaItem>[...base, ...next]) {
    final source = item.source.trim();
    if (source.isEmpty) {
      continue;
    }
    final key = '${item.type.name}:$source:${item.label.trim()}';
    if (!keys.add(key)) {
      continue;
    }
    merged.add(item);
  }
  return merged;
}

WordFieldValue _frozenCoerceExamples(WordFieldValue value) {
  if (value is List) {
    return value
        .map((item) => '$item'.trim())
        .where((item) => item.isNotEmpty)
        .toList();
  }

  final text = '$value';
  if (!text.contains('\n')) return text.trim();

  final rows = text
      .split(RegExp(r'\r?\n'))
      .map((line) => line.replaceFirst(RegExp(r'^[-*\d.\s]+'), '').trim())
      .where((line) => line.isNotEmpty)
      .toList();

  if (rows.length <= 1) return text.trim();
  return rows;
}

List<WordFieldItem> frozenOrderFieldItems(List<WordFieldItem> items) {
  final orderMap = <String, int>{
    for (var i = 0; i < _frozenLegacyOrder.length; i++)
      _frozenLegacyOrder[i]: i,
  };

  items.sort((a, b) {
    final ai = orderMap[a.key] ?? 99999;
    final bi = orderMap[b.key] ?? 99999;
    if (ai != bi) return ai.compareTo(bi);
    return a.label.compareTo(b.label);
  });
  return items;
}

List<WordFieldItem> frozenMergeFieldItems(List<WordFieldItem> items) {
  final merged = <String, WordFieldItem>{};

  for (final item in items) {
    final key = normalizeFieldKey(item.key);
    if (key.isEmpty) continue;
    final value = normalizeFieldValue(item.value);
    if (value == null) continue;

    final label = item.label.trim().isEmpty ? key : item.label.trim();
    final existing = merged[key];
    if (existing == null) {
      merged[key] = WordFieldItem(
        key: key,
        label: legacyFieldLabels[key] ?? label,
        value: value,
        style: item.style,
        tags: _frozenMergeFieldTags(const <String>[], item.tags),
        media: _frozenMergeFieldMedia(const <WordFieldMediaItem>[], item.media),
      );
      continue;
    }

    merged[key] = WordFieldItem(
      key: key,
      label: existing.label,
      value: _frozenMergeFieldValues(existing.value, value),
      style: existing.style.mergeWith(item.style),
      tags: _frozenMergeFieldTags(existing.tags, item.tags),
      media: _frozenMergeFieldMedia(existing.media, item.media),
    );
  }

  return frozenOrderFieldItems(merged.values.toList());
}

List<WordFieldItem> frozenBuildFieldItemsFromRecord(
  Map<String, Object?> record,
) {
  final output = <WordFieldItem>[];

  for (final entry in record.entries) {
    if (entry.key.isEmpty) continue;
    if (isWordKey(entry.key) || isContentKey(entry.key)) continue;

    final key = normalizeFieldKey(entry.key);
    if (key.isEmpty) continue;

    var value = normalizeFieldValue(entry.value);
    if (value == null) continue;
    if (key == 'examples') value = _frozenCoerceExamples(value);

    output.add(
      WordFieldItem(
        key: key,
        label: legacyFieldLabels[key] ?? entry.key.trim(),
        value: value,
      ),
    );
  }

  return frozenMergeFieldItems(output);
}

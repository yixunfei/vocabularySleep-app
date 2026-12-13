part of 'lexicon_legacy_conversion_v2.dart';

List<Map<String, Object?>> _legacyFields(
  LexiconLegacyArchiveV2 archive,
  int wordId,
) {
  final fields = List<LexiconLegacyRowV2>.of(archive.tables['word_fields']!);
  final ids = <int>{};
  for (final row in fields) {
    _legacySortValue(row);
    if (row.integer('id') < 1 ||
        !ids.add(row.integer('id')) ||
        row.integer('word_id') != wordId) {
      throw const FormatException('Legacy field identity mismatch');
    }
  }
  final children = <String, Map<int, List<LexiconLegacyRowV2>>>{};
  for (final table in [
    'word_field_styles',
    'word_field_tags',
    'word_field_media',
  ]) {
    final grouped = children[table] = {};
    final childIds = <int>{};
    for (final row in archive.tables[table]!) {
      final parent = row.integer('word_field_id');
      final key = table == 'word_field_styles' ? parent : row.integer('id');
      if (table != 'word_field_styles') _legacySortValue(row);
      if (key < 1 || !ids.contains(parent) || !childIds.add(key)) {
        throw const FormatException('Dangling or duplicate legacy field child');
      }
      grouped.putIfAbsent(parent, () => []).add(row);
    }
  }
  fields.sort(_legacyOrder);
  return [for (final field in fields) _legacyField(field, children)];
}

Map<String, Object?> _legacyField(
  LexiconLegacyRowV2 field,
  Map<String, Map<int, List<LexiconLegacyRowV2>>> children,
) {
  final id = field.integer('id');
  final originalKey = field.text('field_key');
  final key = normalizeFieldKey(originalKey);
  if (key.trim().isEmpty) throw const FormatException('Empty legacy field key');
  final value = _legacyJson(field.text('field_value_json'));
  final styleJson = field.read('style_json');
  final oldStyle = styleJson == null
      ? <String, Object?>{}
      : _legacyJson(field.text('style_json'));
  if (oldStyle is! Map) {
    throw const FormatException('Invalid legacy field style');
  }
  final styles = children['word_field_styles']![id] ?? [];
  Map<String, Object?> style;
  if (styles.isEmpty) {
    style = Map<String, Object?>.from(oldStyle);
  } else {
    final row = styles.single;
    const names = {
      'background_hex': 'backgroundHex',
      'border_hex': 'borderHex',
      'text_hex': 'textHex',
      'accent_hex': 'accentHex',
    };
    style = {
      for (final pair in names.entries)
        pair.value: _nullableLegacyText(row, pair.key),
    };
    row.account(['word_field_id', ...names.keys]);
  }
  final tags = children['word_field_tags']![id] ?? [];
  final media = children['word_field_media']![id] ?? [];
  tags.sort(_legacyOrder);
  media.sort(_legacyOrder);
  final output = <String, Object?>{
    'key': key,
    'label': field.text('field_label'),
    'value': value,
    'style': style,
    'tags': [for (final row in tags) row.text('tag')],
    'media': [for (final row in media) _legacyMedia(row)],
  };
  field.account([
    'id',
    'word_id',
    if (key == originalKey) 'field_key',
    'field_label',
    'sort_order',
  ]);
  // Keep original JSON bytes as typed evidence even when successfully decoded.
  // JSON whitespace, escaped text and overridden style_json are not discarded.
  for (final row in tags) {
    row.account(['id', 'word_field_id', 'tag', 'sort_order']);
  }
  return output;
}

Map<String, Object?> _legacyMedia(LexiconLegacyRowV2 row) {
  final type = row.text('media_type');
  final source = row.text('media_source');
  if (!{'image', 'audio', 'video', 'file', 'link'}.contains(type) ||
      source.trim().isEmpty) {
    throw const FormatException('Unresolved legacy media reference');
  }
  final output = {
    'type': type,
    'source': source,
    'label': _nullableLegacyText(row, 'media_label'),
    'mimeType': _nullableLegacyText(row, 'mime_type'),
  };
  row.account([
    'id',
    'word_field_id',
    'media_type',
    'media_source',
    'media_label',
    'mime_type',
    'sort_order',
  ]);
  return output;
}

Object? _nullableLegacyText(LexiconLegacyRowV2 row, String name) {
  final value = row.read(name);
  if (value != null && value is! String) {
    throw FormatException('Invalid legacy text $name');
  }
  return value;
}

int _legacyOrder(LexiconLegacyRowV2 a, LexiconLegacyRowV2 b) {
  final left = _legacySortValue(a);
  final right = _legacySortValue(b);
  final order = left == null
      ? (right == null ? 0 : -1)
      : right == null
      ? 1
      : left.compareTo(right);
  return order == 0 ? a.integer('id').compareTo(b.integer('id')) : order;
}

int? _legacySortValue(LexiconLegacyRowV2 row) {
  final value = row.read('sort_order');
  if (value != null && value is! int) {
    throw const FormatException('Ambiguous legacy field ordering');
  }
  return value as int?;
}

Object? _legacyJson(String text) {
  final value = jsonDecode(text);
  void check(Object? item, int depth) {
    if (depth > 28) throw const FormatException('Legacy JSON depth limit');
    if (item is double && (!item.isFinite || item.abs() >= 9007199254740992)) {
      throw const FormatException(
        'Legacy JSON number cannot be safely represented',
      );
    }
    if (item is Map) {
      for (final child in item.values) {
        check(child, depth + 1);
      }
    }
    if (item is List) {
      for (final child in item) {
        check(child, depth + 1);
      }
    }
  }

  check(value, 0);
  return value;
}

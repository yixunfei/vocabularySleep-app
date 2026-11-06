import 'dart:convert';

typedef WordFieldValue = Object;

enum WordFieldMediaType { image, audio, video, file, link }

class WordFieldMediaItem {
  const WordFieldMediaItem({
    required this.type,
    required this.source,
    this.label = '',
    this.mimeType,
  });

  final WordFieldMediaType type;
  final String source;
  final String label;
  final String? mimeType;

  Map<String, Object?> toJsonMap() {
    return <String, Object?>{
      'type': type.name,
      'source': source,
      'label': label,
      'mimeType': mimeType,
    };
  }

  factory WordFieldMediaItem.fromJsonMap(Object? raw) {
    if (raw is! Map) {
      return const WordFieldMediaItem(
        type: WordFieldMediaType.link,
        source: '',
      );
    }
    final typeName = '${raw['type'] ?? 'link'}'.trim();
    final type = WordFieldMediaType.values.firstWhere(
      (item) => item.name == typeName,
      orElse: () => WordFieldMediaType.link,
    );
    return WordFieldMediaItem(
      type: type,
      source: '${raw['source'] ?? ''}'.trim(),
      label: '${raw['label'] ?? ''}'.trim(),
      mimeType: '${raw['mimeType'] ?? ''}'.trim().isEmpty
          ? null
          : '${raw['mimeType']}'.trim(),
    );
  }
}

class WordFieldStyle {
  const WordFieldStyle({
    this.backgroundHex = '',
    this.borderHex = '',
    this.textHex = '',
    this.accentHex = '',
  });

  static const WordFieldStyle empty = WordFieldStyle();

  final String backgroundHex;
  final String borderHex;
  final String textHex;
  final String accentHex;

  bool get isEmpty =>
      backgroundHex.trim().isEmpty &&
      borderHex.trim().isEmpty &&
      textHex.trim().isEmpty &&
      accentHex.trim().isEmpty;

  WordFieldStyle copyWith({
    String? backgroundHex,
    String? borderHex,
    String? textHex,
    String? accentHex,
  }) {
    return WordFieldStyle(
      backgroundHex: backgroundHex ?? this.backgroundHex,
      borderHex: borderHex ?? this.borderHex,
      textHex: textHex ?? this.textHex,
      accentHex: accentHex ?? this.accentHex,
    );
  }

  WordFieldStyle mergeWith(WordFieldStyle next) {
    String choose(String current, String incoming) {
      final normalized = incoming.trim();
      return normalized.isEmpty ? current.trim() : normalized;
    }

    return WordFieldStyle(
      backgroundHex: choose(backgroundHex, next.backgroundHex),
      borderHex: choose(borderHex, next.borderHex),
      textHex: choose(textHex, next.textHex),
      accentHex: choose(accentHex, next.accentHex),
    );
  }

  Map<String, Object?> toJsonMap() {
    return <String, Object?>{
      'backgroundHex': backgroundHex.trim(),
      'borderHex': borderHex.trim(),
      'textHex': textHex.trim(),
      'accentHex': accentHex.trim(),
    };
  }

  factory WordFieldStyle.fromJsonMap(Object? raw) {
    if (raw is! Map) return WordFieldStyle.empty;
    return WordFieldStyle(
      backgroundHex: '${raw['backgroundHex'] ?? ''}'.trim(),
      borderHex: '${raw['borderHex'] ?? ''}'.trim(),
      textHex: '${raw['textHex'] ?? ''}'.trim(),
      accentHex: '${raw['accentHex'] ?? ''}'.trim(),
    );
  }
}

class WordFieldItem {
  const WordFieldItem({
    required this.key,
    required this.label,
    required this.value,
    this.style = WordFieldStyle.empty,
    this.tags = const <String>[],
    this.media = const <WordFieldMediaItem>[],
  });

  final String key;
  final String label;
  final WordFieldValue value;
  final WordFieldStyle style;
  final List<String> tags;
  final List<WordFieldMediaItem> media;

  WordFieldItem copyWith({
    String? key,
    String? label,
    WordFieldValue? value,
    WordFieldStyle? style,
    List<String>? tags,
    List<WordFieldMediaItem>? media,
  }) {
    return WordFieldItem(
      key: key ?? this.key,
      label: label ?? this.label,
      value: value ?? this.value,
      style: style ?? this.style,
      tags: tags ?? this.tags,
      media: media ?? this.media,
    );
  }

  List<String> asList() {
    final fieldValue = value;
    if (fieldValue is List) {
      return fieldValue
          .map((item) => '$item'.trim())
          .where((item) => item.isNotEmpty)
          .toList();
    }
    final text = '$fieldValue'.trim();
    return text.isEmpty ? const [] : [text];
  }

  String asText() => asList().join('\n');

  Map<String, Object?> toJsonMap() {
    final output = <String, Object?>{
      'key': key,
      'label': label,
      'value': value,
    };
    if (!style.isEmpty) {
      output['style'] = style.toJsonMap();
    }
    if (tags.isNotEmpty) {
      output['tags'] = tags;
    }
    if (media.isNotEmpty) {
      output['media'] = media
          .map((item) => item.toJsonMap())
          .toList(growable: false);
    }
    return output;
  }
}

class LegacyWordFields {
  const LegacyWordFields({
    this.meaning,
    this.examples,
    this.etymology,
    this.roots,
    this.affixes,
    this.variations,
    this.memory,
    this.story,
  });

  final String? meaning;
  final List<String>? examples;
  final String? etymology;
  final String? roots;
  final String? affixes;
  final String? variations;
  final String? memory;
  final String? story;
}

const Map<String, String> legacyFieldLabels = <String, String>{
  'meaning': 'Meaning',
  'meanings_zh': 'Chinese Meanings',
  'pronunciations': 'Pronunciations',
  'parts_of_speech': 'Parts of Speech',
  'examples': 'Examples',
  'collocations': 'Collocations',
  'phrases': 'Phrases',
  'usage': 'Usage',
  'confusions': 'Confusions',
  'synonyms': 'Synonyms',
  'antonyms': 'Antonyms',
  'related': 'Related Words',
  'derived': 'Derived Words',
  'similar_words': 'Similar Words',
  'etymology': 'Etymology',
  'roots': 'Roots',
  'affixes': 'Affixes',
  'morphology': 'Morphology',
  'variations': 'Variations',
  'frequency_rank': 'Frequency Rank',
  'tags': 'Tags',
  'media': 'Media',
  'memory': 'Memory',
  'culture': 'Culture',
  'story': 'Story',
};

bool isLegacyFieldKey(String key) {
  return legacyFieldLabels.containsKey(normalizeFieldKey(key));
}

const List<String> _legacyOrder = <String>[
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

const Map<String, String> _legacyKeyAliases = <String, String>{
  'meaning': 'meaning',
  'pronunciations': 'pronunciations',
  'pronunciation': 'pronunciations',
  '音标': 'pronunciations',
  '发音': 'pronunciations',
  'parts_of_speech': 'parts_of_speech',
  'part_of_speech': 'parts_of_speech',
  'partsofspeech': 'parts_of_speech',
  '词性': 'parts_of_speech',
  'definition': 'meaning',
  'translation': 'meaning',
  '释义': 'meaning',
  '中文释义': 'meaning',
  '中文含义': 'meaning',
  '含义': 'meaning',
  '分析词义': 'meaning',
  'examples': 'examples',
  'example': 'examples',
  'sentences': 'examples',
  'sentence': 'examples',
  '例句': 'examples',
  '列举例句': 'examples',
  '场景化例句': 'examples',
  '使用示例': 'examples',
  'collocations': 'collocations',
  'collocation': 'collocations',
  '搭配': 'collocations',
  '固定搭配': 'collocations',
  '常见搭配': 'collocations',
  'etymology': 'etymology',
  'origin': 'etymology',
  '词源': 'etymology',
  '词根词源': 'etymology',
  '发展历史和文化背景': 'culture',
  '发展历史与文化背景': 'culture',
  'roots': 'roots',
  'root': 'roots',
  '词根': 'roots',
  '词根分析': 'roots',
  '词根溯源': 'roots',
  'affixes': 'affixes',
  'affix': 'affixes',
  'suffix': 'affixes',
  'prefix': 'affixes',
  'affix_hints': 'affixes',
  '词缀分析': 'affixes',
  '词缀': 'affixes',
  'morphology': 'morphology',
  '形态': 'morphology',
  '构词': 'morphology',
  'variations': 'variations',
  'variation': 'variations',
  'forms': 'variations',
  'form': 'variations',
  '变形': 'variations',
  '形态变形': 'variations',
  '单词变形': 'variations',
  'phrases': 'phrases',
  'phrase': 'phrases',
  '词组': 'phrases',
  '短语': 'phrases',
  'synonyms': 'synonyms',
  'synonym': 'synonyms',
  '近义词': 'synonyms',
  'antonyms': 'antonyms',
  'antonym': 'antonyms',
  '反义词': 'antonyms',
  'related': 'related',
  'related_words': 'related',
  '相关词': 'related',
  'derived': 'derived',
  'derived_words': 'derived',
  '派生词': 'derived',
  'similar_words': 'similar_words',
  'similar': 'similar_words',
  '形近词': 'similar_words',
  '近形词': 'similar_words',
  'meanings_zh': 'meanings_zh',
  '中文义项': 'meanings_zh',
  '义项': 'meanings_zh',
  'frequency_rank': 'frequency_rank',
  'frequency': 'frequency_rank',
  '词频': 'frequency_rank',
  'rank': 'frequency_rank',
  'tags': 'tags',
  'tag': 'tags',
  'media': 'media',
  'memory': 'memory',
  'mnemonic': 'memory',
  '记忆技巧': 'memory',
  '记忆辅助': 'memory',
  '记忆辅助策略': 'memory',
  '记忆': 'memory',
  'story': 'story',
  '文化小故事': 'story',
  '趣味文化小故事': 'story',
  '小故事': 'story',
  '故事': 'story',
  'usage': 'usage',
  '用法': 'usage',
  '用法说明': 'usage',
  '语境提示': 'usage',
  'confusions': 'confusions',
  'confusion': 'confusions',
  '易混淆': 'confusions',
  '易混词': 'confusions',
  '辨析': 'confusions',
  'culture': 'culture',
  '文化背景': 'culture',
  '历史背景': 'culture',
};

const Set<String> _wordKeyAliases = <String>{
  'word',
  'term',
  'vocabulary',
  'headword',
  'title',
  '目标单词',
  '单词',
  '英文单词',
  '目标词',
  '词汇',
};

const Set<String> _contentKeyAliases = <String>{
  'content',
  'raw_content',
  'definition_content',
  'body',
};

final _fieldKeyResults = <String, String>{};
final _simpleFieldKey = RegExp(r'^[\u4e00-\u9fff_a-zA-Z0-9-]+$');
final _invalidFieldKeyCharacters = RegExp(r'[^a-z0-9\u4e00-\u9fff]+');
final _fieldKeyEdgeUnderscores = RegExp(r'^_+|_+$');

String normalizeFieldKey(String rawKey) {
  // Retain only short immutable inputs; bound memory independently of the book.
  if (rawKey.length > 256) return _normalizeFieldKeyUncached(rawKey);
  final cached = _fieldKeyResults[rawKey];
  if (cached != null) return cached;
  final result = _normalizeFieldKeyUncached(rawKey);
  if (_fieldKeyResults.length >= 128) _fieldKeyResults.clear();
  _fieldKeyResults[rawKey] = result;
  return result;
}

String _normalizeFieldKeyUncached(String rawKey) {
  final trimmed = rawKey.trim();
  if (trimmed.isEmpty) return '';
  final normalized = trimmed.toLowerCase();
  final legacy = _legacyKeyAliases[normalized];
  if (legacy != null) return legacy;
  if (legacyFieldLabels.containsKey(normalized)) {
    return normalized;
  }

  if (_simpleFieldKey.hasMatch(trimmed)) return trimmed;

  final sanitized = normalized
      .replaceAll(_invalidFieldKeyCharacters, '_')
      .replaceAll(_fieldKeyEdgeUnderscores, '');
  return sanitized.isNotEmpty ? sanitized : trimmed;
}

bool isWordKey(String key) =>
    _wordKeyAliases.contains(key.trim().toLowerCase());

bool isContentKey(String key) =>
    _contentKeyAliases.contains(key.trim().toLowerCase());

// Stable multiline text needs only trim. NEL is trimmed by String.trimRight
// but is not part of RegExp's whitespace class. Consecutive LF falls back too.
bool _displayTextNeedsNormalization(String text) {
  var previous = -1;
  for (var i = 0; i < text.length; i++) {
    final code = text.codeUnitAt(i);
    if (code == 0 || code == 13 || code == 9 || code == 92) return true;
    if (code == 32 && previous == 32) return true;
    if (code == 10 && _displayLineWhitespace(previous)) return true;
    previous = code;
  }
  return false;
}

// RegExp whitespace plus NEL, matching the original multiline predicate.
bool _displayLineWhitespace(int code) =>
    (code >= 9 && code <= 13) ||
    code == 32 ||
    code == 0x85 ||
    code == 0xa0 ||
    code == 0x1680 ||
    (code >= 0x2000 && code <= 0x200a) ||
    code == 0x2028 ||
    code == 0x2029 ||
    code == 0x202f ||
    code == 0x205f ||
    code == 0x3000 ||
    code == 0xfeff;
final _repeatedDisplayBackslashes = RegExp(r'\\{2,}');
final _displayHorizontalWhitespace = RegExp(r'[ \t]+');
final _displayExtraNewlines = RegExp(r'\n{3,}');
final _displayWhitelistedEscape = RegExp(r'''\\([nrt"'/])''');

// Exact inputs only: nested escapes need not be idempotent. Bound retained text
// independently of wordbook size; never retain mutable field/list objects here.
final _displayTextResults = <String, String>{};
var _displayTextResultUnits = 0;

String sanitizeDisplayText(String raw) {
  if (raw.isEmpty) return '';
  if (raw.length > 4096) return _sanitizeDisplayTextUncached(raw);
  final cached = _displayTextResults[raw];
  if (cached != null) return cached;
  final result = _sanitizeDisplayTextUncached(raw);
  final units = raw.length + result.length;
  if (_displayTextResults.length >= 128 ||
      _displayTextResultUnits + units > 65536) {
    _displayTextResults.clear();
    _displayTextResultUnits = 0;
  }
  _displayTextResults[raw] = result;
  _displayTextResultUnits += units;
  return result;
}

String _sanitizeDisplayTextUncached(String raw) {
  var text = raw;
  if (text.isEmpty) return '';
  if (!_displayTextNeedsNormalization(text)) return text.trim();

  if (text.contains('\u0000')) text = text.replaceAll('\u0000', '');
  if (text.contains('\r')) {
    text = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  }
  // Check after control-character removal, which may join an escape sequence.
  if (text.contains('\\')) {
    text = _decodeWhitelistedEscapes(text);
    if (text.contains(r'\\')) {
      text = text.replaceAll(_repeatedDisplayBackslashes, '\\');
    }
  }

  // A single space is already canonical; avoid scanning it with a replacer.
  if (text.contains('\t') || text.contains('  ')) {
    text = text.replaceAll(_displayHorizontalWhitespace, ' ');
  }
  text = text.contains('\n')
      ? text.split('\n').map((line) => line.trimRight()).join('\n').trim()
      : text.trim();
  if (text.contains('\n\n\n')) {
    text = text.replaceAll(_displayExtraNewlines, '\n\n');
  }
  return text;
}

String _decodeWhitelistedEscapes(String raw) {
  var text = raw;
  text = text
      .replaceAll(r'\\r\\n', r'\n')
      .replaceAll(r'\\n', r'\n')
      .replaceAll(r'\\r', r'\r')
      .replaceAll(r'\\t', r'\t')
      .replaceAll(r'\\\"', r'\"')
      .replaceAll(r"\\'", r"\'")
      .replaceAll(r'\\/', r'\/');

  return text.replaceAllMapped(_displayWhitelistedEscape, (match) {
    final code = match.group(1);
    return switch (code) {
      'n' => '\n',
      'r' => '\n',
      't' => ' ',
      '"' => '"',
      "'" => "'",
      '/' => '/',
      _ => match.group(0) ?? '',
    };
  });
}

WordFieldValue? normalizeFieldValue(Object? value) {
  if (value == null) return null;

  if (value is List) {
    final list = value
        .map((item) {
          if (item == null) return '';
          if (item is String) return sanitizeDisplayText(item);
          if (item is num || item is bool) return '$item';
          return sanitizeDisplayText(jsonEncode(item));
        })
        .where((item) => item.isNotEmpty)
        .toList();
    return list.isEmpty ? null : list;
  }

  if (value is String) {
    final text = sanitizeDisplayText(value);
    return text.isEmpty ? null : text;
  }

  if (value is num || value is bool) return '$value';

  final text = sanitizeDisplayText(jsonEncode(value));
  if (text == '{}' || text == '[]') return null;
  return text;
}

WordFieldValue _mergeFieldValues(WordFieldValue base, WordFieldValue next) {
  return next;
}

List<String> _mergeFieldTags(List<String> base, List<String> next) {
  final merged = <String>[];
  if (base.isEmpty && next.isEmpty) return merged;
  for (final tag in <String>[...base, ...next]) {
    final normalized = tag.trim();
    if (normalized.isEmpty || merged.contains(normalized)) {
      continue;
    }
    merged.add(normalized);
  }
  return merged;
}

List<WordFieldMediaItem> _mergeFieldMedia(
  List<WordFieldMediaItem> base,
  List<WordFieldMediaItem> next,
) {
  final merged = <WordFieldMediaItem>[];
  if (base.isEmpty && next.isEmpty) return merged;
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

WordFieldValue _coerceExamples(WordFieldValue value) {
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

final _legacyFieldOrderIndexes = <String, int>{
  for (var i = 0; i < _legacyOrder.length; i++) _legacyOrder[i]: i,
};

List<WordFieldItem> orderFieldItems(List<WordFieldItem> items) {
  items.sort((a, b) {
    final ai = _legacyFieldOrderIndexes[a.key] ?? 99999;
    final bi = _legacyFieldOrderIndexes[b.key] ?? 99999;
    if (ai != bi) return ai.compareTo(bi);
    return a.label.compareTo(b.label);
  });
  return items;
}

List<WordFieldItem> mergeFieldItems(List<WordFieldItem> items) {
  if (items.isEmpty) return <WordFieldItem>[];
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
        tags: _mergeFieldTags(const <String>[], item.tags),
        media: _mergeFieldMedia(const <WordFieldMediaItem>[], item.media),
      );
      continue;
    }

    merged[key] = WordFieldItem(
      key: key,
      label: existing.label,
      value: _mergeFieldValues(existing.value, value),
      style: existing.style.mergeWith(item.style),
      tags: _mergeFieldTags(existing.tags, item.tags),
      media: _mergeFieldMedia(existing.media, item.media),
    );
  }

  return orderFieldItems(merged.values.toList());
}

List<WordFieldItem> buildFieldItemsFromRecord(Map<String, Object?> record) {
  final output = <WordFieldItem>[];

  for (final entry in record.entries) {
    if (entry.value == null) continue;
    if (entry.key.isEmpty) continue;
    if (isWordKey(entry.key) || isContentKey(entry.key)) continue;

    final key = normalizeFieldKey(entry.key);
    if (key.isEmpty) continue;

    var value = normalizeFieldValue(entry.value);
    if (value == null) continue;
    if (key == 'examples') value = _coerceExamples(value);

    output.add(
      WordFieldItem(
        key: key,
        label: legacyFieldLabels[key] ?? entry.key.trim(),
        value: value,
      ),
    );
  }

  return mergeFieldItems(output);
}

List<WordFieldItem> parseFieldItemsJson(String raw) {
  if (raw.trim().isEmpty) return const [];

  try {
    return parseDecodedFieldItems(jsonDecode(raw));
  } catch (_) {
    return const [];
  }
}

/// Accepts a tree already produced by jsonDecode; keeps the JSON parser rules.
List<WordFieldItem> parseDecodedFieldItems(Object? decoded) {
  try {
    if (decoded is! List) return const [];

    final items = <WordFieldItem>[];
    for (final entry in decoded) {
      if (entry is! Map) continue;
      final key = normalizeFieldKey('${entry['key'] ?? ''}');
      if (key.isEmpty) continue;
      final label = '${entry['label'] ?? key}'.trim();
      final value = normalizeFieldValue(entry['value']);
      if (value == null) continue;

      items.add(
        WordFieldItem(
          key: key,
          label: label.isEmpty ? key : label,
          value: value,
          style: WordFieldStyle.fromJsonMap(entry['style']),
          tags:
              (entry['tags'] is List
                      ? (entry['tags'] as List)
                            .map((item) => '$item'.trim())
                            .where((item) => item.isNotEmpty)
                            .toList(growable: false)
                      : const <String>[])
                  .cast<String>(),
          media:
              (entry['media'] is List
                      ? (entry['media'] as List)
                            .map(WordFieldMediaItem.fromJsonMap)
                            .where((item) => item.source.trim().isNotEmpty)
                            .toList(growable: false)
                      : const <WordFieldMediaItem>[])
                  .cast<WordFieldMediaItem>(),
        ),
      );
    }
    return mergeFieldItems(items);
  } catch (_) {
    return const [];
  }
}

String stringifyFieldItems(List<WordFieldItem> items) {
  final normalized = mergeFieldItems(items);
  return jsonEncode(normalized.map((item) => item.toJsonMap()).toList());
}

LegacyWordFields toLegacyFields(List<WordFieldItem> items) {
  String? getText(String key) {
    final item = items
        .where((entry) => entry.key == key)
        .cast<WordFieldItem?>()
        .firstOrNull;
    return item?.asText();
  }

  List<String>? getList(String key) {
    final item = items
        .where((entry) => entry.key == key)
        .cast<WordFieldItem?>()
        .firstOrNull;
    final list = item?.asList() ?? const <String>[];
    return list.isEmpty ? null : list;
  }

  return LegacyWordFields(
    meaning: getText('meaning'),
    examples: getList('examples'),
    etymology: getText('etymology'),
    roots: getText('roots'),
    affixes: getText('affixes'),
    variations: getText('variations'),
    memory: getText('memory'),
    story: getText('story'),
  );
}

List<WordFieldItem> parseSectionedContent(String content) {
  final text = sanitizeDisplayText(content);
  if (text.isEmpty) return const [];

  final items = <WordFieldItem>[];

  final markdownPattern = RegExp(
    r'(?:^|\r?\n)#{1,6}\s+([^\r\n]+)\r?\n\r?\n([\s\S]*?)(?=\r?\n\r?\n#{1,6}\s+|$)',
    multiLine: true,
  );
  final markdownMatches = markdownPattern.allMatches(text);
  for (final match in markdownMatches) {
    final rawLabel = (match.group(1) ?? '').trim();
    final body = (match.group(2) ?? '').trim();
    if (rawLabel.isEmpty || body.isEmpty) continue;

    final key = normalizeFieldKey(rawLabel);
    var value = normalizeFieldValue(body);
    if (value == null) continue;
    if (key == 'examples') value = _coerceExamples(value);

    items.add(
      WordFieldItem(
        key: key,
        label: legacyFieldLabels[key] ?? rawLabel,
        value: value,
      ),
    );
  }

  if (items.isNotEmpty) return mergeFieldItems(items);

  return const <WordFieldItem>[];
}

extension<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    if (!iterator.moveNext()) return null;
    return iterator.current;
  }
}

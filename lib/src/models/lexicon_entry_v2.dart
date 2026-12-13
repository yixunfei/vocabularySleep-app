import 'dart:convert';

/// Immutable canonical content. Study progress belongs to a separate item.
class LexiconEntryV2 {
  LexiconEntryV2._(this.data);

  final Map<String, Object?> data;

  String get entryId => data['entry_id']! as String;
  String get revision => data['revision']! as String;
  String get lemma => data['lemma']! as String;
  String get language => data['language']! as String;
  List<Object?> get senses => data['senses']! as List<Object?>;

  factory LexiconEntryV2.fromJson(Map<String, Object?> input) {
    const required = {'entry_id', 'revision', 'lemma', 'language', 'senses'};
    const optional = {
      'pronunciations',
      'examples',
      'forms',
      'relations',
      'media',
      'style',
      'extensions',
    };
    if (!input.keys.toSet().containsAll(required) ||
        input.keys.any((k) => !required.contains(k) && !optional.contains(k))) {
      throw const FormatException('Invalid lexical entry fields');
    }
    for (final key in ['entry_id', 'revision', 'lemma', 'language']) {
      if (input[key] is! String || (input[key]! as String).trim().isEmpty) {
        throw FormatException('Invalid lexical $key');
      }
    }
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(input['revision']! as String) ||
        !RegExp(
          r'^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$',
        ).hasMatch(input['entry_id']! as String) ||
        !_language(input['language'])) {
      throw const FormatException('Invalid lexical identity or language');
    }
    final senses = input['senses'];
    if (senses is! List || senses.isEmpty) {
      throw const FormatException('Missing lexical senses');
    }
    var glossCount = 0;
    for (final sense in senses) {
      if (sense is! Map ||
          sense['glosses'] is! List ||
          sense.keys.any(
            (k) => !{'pos', 'glosses', 'extensions'}.contains(k),
          ) ||
          (sense.containsKey('pos') && sense['pos'] is! String) ||
          (sense.containsKey('extensions') && sense['extensions'] is! Map)) {
        throw const FormatException('Invalid lexical sense');
      }
      for (final gloss in sense['glosses'] as List) {
        if (gloss is! Map ||
            !_language(gloss['language']) ||
            gloss['text'] is! String ||
            (gloss['text'] as String).trim().isEmpty) {
          throw const FormatException('Invalid lexical gloss');
        }
        glossCount++;
      }
    }
    if (glossCount == 0) throw const FormatException('Missing lexical gloss');
    return LexiconEntryV2._(_freeze(input, 0)! as Map<String, Object?>);
  }

  /// Keeps language-specific meanings separate; never selects another language
  /// merely because it happens to be first in the source record.
  List<String> glossesFor(String language) => [
    for (final sense in senses)
      for (final gloss in (sense! as Map)['glosses'] as List)
        if ((gloss as Map)['language'] == language) gloss['text'] as String,
  ];

  String toJson() => jsonEncode(data);

  static bool _language(Object? value) =>
      value is String &&
      RegExp(r'^[A-Za-z]{2,8}(-[A-Za-z0-9]{1,8})*$').hasMatch(value);

  static Object? _freeze(Object? value, int depth) {
    if (depth > 32) throw const FormatException('Lexical depth limit');
    if (value is Map) {
      if (value.keys.any((k) => k is! String)) {
        throw const FormatException('Non-string lexical key');
      }
      return Map<String, Object?>.unmodifiable({
        for (final entry in value.entries)
          entry.key as String: _freeze(entry.value, depth + 1),
      });
    }
    if (value is List) {
      return List<Object?>.unmodifiable(
        value.map((v) => _freeze(v, depth + 1)),
      );
    }
    if (value == null ||
        value is String ||
        value is bool ||
        (value is num && value.isFinite)) {
      return value;
    }
    throw const FormatException('Non-JSON lexical value');
  }
}

class LexiconItemSummaryV2 {
  const LexiconItemSummaryV2({
    required this.itemId,
    required this.entryId,
    required this.revision,
    required this.lemma,
    required this.language,
    required this.ordinal,
  });

  final String itemId;
  final String entryId;
  final String revision;
  final String lemma;
  final String language;
  final int ordinal;
}

class LexiconEntryRefV2 {
  const LexiconEntryRefV2(this.entryId, this.revision);
  final String entryId;
  final String revision;
}

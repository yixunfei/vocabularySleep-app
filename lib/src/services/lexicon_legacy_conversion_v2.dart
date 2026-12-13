import 'dart:convert';

import '../models/lexicon_entry_v2.dart';
import '../models/lexicon_legacy_conversion_v2.dart';
import '../models/lexicon_overlay_v2.dart';
import '../models/lexicon_revision_v2.dart';
import '../models/word_field.dart' show normalizeFieldKey;
import 'lexicon_legacy_archive_v2.dart';

part 'lexicon_legacy_fields_v2.dart';

/// Uses an explicitly bound, verified upstream identity and declared book
/// languages. It never guesses correspondence or claims to recover edit history.
LexiconLegacyConversionV2 convertLexiconLegacyWordV2({
  required Iterable<String> records,
  required String expectedLegacySha256,
  required int oldWordId,
  required int oldBookId,
  required LexiconEntryV2 upstream,
  required String glossLanguage,
}) {
  if (lexiconContentRevisionV2(upstream.data) != upstream.revision ||
      !RegExp(r'^[A-Za-z]{2,8}(-[A-Za-z0-9]{1,8})*$').hasMatch(glossLanguage)) {
    throw const FormatException(
      'Unverified legacy conversion base or language',
    );
  }
  final archive = LexiconLegacyArchiveV2.read(records, expectedLegacySha256);
  final word = archive.tables['words']!.single;
  if (word.integer('id') != oldWordId ||
      oldWordId < 1 ||
      word.integer('wordbook_id') != oldBookId ||
      oldBookId < 1) {
    throw const FormatException('Legacy conversion identity mismatch');
  }
  final lemma = word.text('word');
  final fields = _legacyFields(archive, oldWordId);
  final senses = _legacySenses(fields, word, glossLanguage);
  word.account([
    'id',
    'wordbook_id',
    'word',
    'search_word',
    'search_meaning',
    'search_details',
    'search_word_compact',
    'search_details_compact',
  ]);
  // meaning/primary_gloss/recovery/source payloads remain typed evidence: they
  // may disagree with fields. No derived-cache equivalence is assumed here.
  final remainder = archive.remaining();
  final current = LexiconEntryV2.fromJson({
    'entry_id': upstream.entryId,
    'revision': upstream.revision,
    'lemma': lemma,
    'language': upstream.language,
    'senses': senses,
    'extensions': {
      'source': {'fields': fields},
      'legacy_storage': {
        'format': 'legacy.typed-remainder.v1',
        'word_id': oldWordId,
        'wordbook_id': oldBookId,
        'sha256': expectedLegacySha256,
        'rows': remainder,
      },
    },
  });
  if (utf8.encode(current.toJson()).length > 4 * 1024 * 1024) {
    throw const FormatException('Converted legacy content size limit');
  }
  // Also rejects unpaired surrogates before accepting effective content.
  final contentSha256 = lexiconContentRevisionV2(current.data);
  final operations = <LexiconOverlayOp>[
    for (final key in {...upstream.data.keys, ...current.data.keys})
      if (!{'entry_id', 'revision'}.contains(key) &&
          !LexiconValueSlot(
            upstream.data.containsKey(key),
            upstream.data[key],
          ).sameAs(
            LexiconValueSlot(current.data.containsKey(key), current.data[key]),
          ))
        if (current.data.containsKey(key))
          LexiconOverlayOp.set([key], current.data[key])
        else
          LexiconOverlayOp.clear([key]),
  ];
  final resolved = LexiconOverlayV2.resolve(
    base: upstream,
    upstream: upstream,
    operations: operations,
  );
  if (!LexiconValueSlot(
    true,
    resolved.entry.data,
  ).sameAs(LexiconValueSlot(true, current.data))) {
    throw StateError('Legacy overlay does not reproduce captured content');
  }
  return LexiconLegacyConversionV2(
    current: current,
    operations: operations,
    legacySha256: expectedLegacySha256,
    contentSha256: contentSha256,
    preservedRows: remainder.length,
    mediaReferences: fields.fold(0, (n, f) => n + (f['media'] as List).length),
  );
}

List<Map<String, Object?>> _legacySenses(
  List<Map<String, Object?>> fields,
  LexiconLegacyRowV2 word,
  String language,
) {
  final senses = <Map<String, Object?>>[];
  for (final field in fields) {
    if (!{'meaning', 'meanings_zh', 'glosses'}.contains(field['key'])) continue;
    final glosses = _legacyGlosses(
      field['value'],
      field['key'] == 'meanings_zh' ? 'zh' : language,
    );
    if (glosses.isNotEmpty) senses.add({'glosses': glosses});
  }
  if (senses.isEmpty) {
    final meaning = word.text('meaning', nullable: true);
    final primary = word.text('primary_gloss', nullable: true);
    final text = meaning.trim().isNotEmpty ? meaning : primary;
    if (text.trim().isEmpty) {
      throw const FormatException('Legacy word has no unambiguous gloss');
    }
    senses.add({
      'glosses': [
        {'language': language, 'text': text},
      ],
    });
  }
  return senses;
}

List<Map<String, Object?>> _legacyGlosses(Object? value, String language) {
  if (value == null) return [];
  final output = <Map<String, Object?>>[];
  for (final item in value is List ? value : [value]) {
    if (item is String) {
      if (item.trim().isNotEmpty) {
        output.add({'language': language, 'text': item});
      }
    } else if (item is Map &&
        item['text'] is String &&
        item['language'] is String) {
      output.add(Map<String, Object?>.from(item));
    } else {
      throw const FormatException('Ambiguous legacy meaning value');
    }
  }
  return output;
}

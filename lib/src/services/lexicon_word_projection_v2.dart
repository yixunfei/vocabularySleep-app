import 'dart:convert';
import 'package:crypto/crypto.dart';

import '../models/lexicon_entry_v2.dart';
import '../models/lexicon_local_media_reference_v2.dart';
import '../models/word_entry.dart';
import '../models/word_field.dart';
import '../repositories/lexicon_user_store_v2.dart';

typedef LexiconFieldLabelV2 = String Function(String key);
typedef LexiconMediaResolverV2 = WordFieldMediaItem? Function(Map reference);

String encodeLexiconReferenceV2({
  required LexiconStudyBindingV2 binding,
  required String packageId,
  required String revision,
  required String? overlayRevision,
  required String glossLanguage,
}) => jsonEncode({
  'schema': 'lexicon.ref.v2',
  'package_id': packageId,
  'study_id': binding.studyId,
  'book_id': binding.bookId,
  'book_item_id': binding.bookItemId,
  'entry_id': binding.entryId,
  'revision': revision,
  'overlay_revision': overlayRevision,
  'gloss_language': glossLanguage,
});

/// A disposable presentation of one study item. Canonical content remains
/// intact alongside the presentation; this is not a new persistence format.
class LexiconWordProjectionV2 {
  const LexiconWordProjectionV2._(
    this.content,
    this.binding,
    this.word,
    this.glossLanguage,
    this.cacheRevision,
    this.packageId,
  );
  final LexiconEntryV2 content;
  final LexiconStudyBindingV2 binding;
  final WordEntry word;
  final String glossLanguage;
  final String cacheRevision;
  final String packageId;

  /// Presentation caches also distinguish occurrence, package and labels.
  String get cacheKey => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            binding.studyId,
            packageId,
            cacheRevision,
            glossLanguage,
            for (final field in word.fields) [field.key, field.label],
          ]),
        ),
      )
      .toString();

  factory LexiconWordProjectionV2.fromView({
    required LexiconUserViewV2 view,
    required LexiconStudyBindingV2 binding,
    required int wordbookId,
    required int ordinal,
    required String glossLanguage,
    required String packageId,
    required LexiconFieldLabelV2 fieldLabel,
    LexiconMediaResolverV2? resolveMedia,
  }) {
    final entry = view.resolution.entry;
    if (binding.entryId != entry.entryId ||
        binding.localId < 1 ||
        wordbookId < 1 ||
        ordinal < 1 ||
        glossLanguage.trim().isEmpty ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(packageId)) {
      throw ArgumentError('Invalid lexical projection identity or language');
    }
    final fields = presentationFields(
      entry,
      glossLanguage,
      fieldLabel,
      resolveMedia,
    );
    final meanings = entry.glossesFor(glossLanguage);
    final word = WordEntry(
      id: binding.localId,
      wordbookId: wordbookId,
      word: entry.lemma,
      entryUid: binding.studyId,
      sortIndex: ordinal,
      schemaVersion: 'pipeline.v2.0',
      meaning: meanings.join('\n'),
      primaryGloss: meanings.isEmpty ? '' : meanings.first,
      fields: fields,
      sourceLanguage: entry.language,
      // A small version locator, never a duplicated full canonical payload.
      sourcePayloadJson: encodeLexiconReferenceV2(
        binding: binding,
        packageId: packageId,
        revision: entry.revision,
        overlayRevision: view.overlayRevision,
        glossLanguage: glossLanguage,
      ),
    );
    return LexiconWordProjectionV2._(
      entry,
      binding,
      word,
      glossLanguage,
      view.cacheRevision,
      packageId,
    );
  }

  static List<WordFieldItem> presentationFields(
    LexiconEntryV2 entry,
    String language,
    LexiconFieldLabelV2 label,
    LexiconMediaResolverV2? media,
  ) {
    final output = <WordFieldItem>[];
    final meanings = entry.glossesFor(language);
    var meaningStyle = WordFieldStyle.empty;
    final meaningTags = <String>[];
    final attachments = entry.data['media'];
    final meaningMedia = <WordFieldMediaItem>[
      if (media != null && attachments is List)
        for (final ref in attachments.whereType<Map>().where(
          LexiconLocalMediaReferenceV2.isAttachment,
        ))
          ?media(ref),
    ];
    final extensions = entry.data['extensions'];
    final source = extensions is Map && extensions['source'] is Map
        ? extensions['source'] as Map
        : const {};
    final dynamicFields = source['fields'];
    if (dynamicFields is List) {
      for (final raw in dynamicFields) {
        if (raw is! Map || raw['key'] is! String) continue;
        final key = raw['key'] as String;
        // Canonical language-tagged meanings override source display copies.
        if ({'meaning', 'meanings_zh', 'glosses'}.contains(key)) {
          meaningStyle = meaningStyle.mergeWith(
            WordFieldStyle.fromJsonMap(raw['style']),
          );
          if (raw['tags'] is List) {
            meaningTags.addAll((raw['tags'] as List).whereType<String>());
          }
          if (media != null && meanings.isNotEmpty && raw['media'] is List) {
            for (final reference in (raw['media'] as List).whereType<Map>()) {
              final resolved = media(reference);
              if (resolved != null) meaningMedia.add(resolved);
            }
          }
          continue;
        }
        final value = normalizeFieldValue(raw['value']);
        if (value == null) {
          if (media != null && raw['media'] is List) {
            for (final ref in (raw['media'] as List).whereType<Map>().where(
              LexiconLocalMediaReferenceV2.isAttachment,
            )) {
              final attachment = media(ref);
              if (attachment != null) meaningMedia.add(attachment);
            }
          }
          continue;
        }
        output.add(
          WordFieldItem(
            key: key,
            label: raw['label'] is String && (raw['label'] as String).isNotEmpty
                ? raw['label'] as String
                : label(key),
            value: value,
            style: WordFieldStyle.fromJsonMap(raw['style']),
            tags: raw['tags'] is List
                ? (raw['tags'] as List).whereType<String>().toList()
                : const [],
            media: [
              if (media != null && raw['media'] is List)
                for (final reference in (raw['media'] as List).whereType<Map>())
                  ?media(reference),
            ],
          ),
        );
      }
    }
    final notes = source['notes'];
    for (final key in [
      'etymology',
      'roots',
      'affixes',
      'variations',
      'memory',
      'story',
      'usage',
      'phrases',
      'synonyms',
      'antonyms',
      'collocations',
    ]) {
      final value = normalizeFieldValue(
        notes is Map && notes.containsKey(key) ? notes[key] : source[key],
      );
      if (value != null) {
        output.add(WordFieldItem(key: key, label: label(key), value: value));
      }
    }
    _addText(
      output,
      'pronunciations',
      _textValues(entry.data['pronunciations'], const ['ipa', 'text']),
      label,
    );
    if (!output.any((field) => field.key == 'pronunciations')) {
      final sourcePhonetic = _textValues(source['phonetic'], const []);
      _addText(
        output,
        'pronunciations',
        sourcePhonetic.isNotEmpty
            ? sourcePhonetic
            : _textValues([
                source['ipa_uk'],
                source['ipa_us'],
              ], const []).toSet().toList(),
        label,
      );
    }
    _addText(
      output,
      'examples',
      _textValues(entry.data['examples'], const ['text', 'sentence']),
      label,
    );
    _addText(
      output,
      'meaning',
      meanings,
      label,
      style: meaningStyle,
      tags: meaningTags,
      media: meaningMedia,
    );
    return List.unmodifiable(output);
  }

  static void _addText(
    List<WordFieldItem> fields,
    String key,
    List<String> values,
    LexiconFieldLabelV2 label, {
    WordFieldStyle style = WordFieldStyle.empty,
    List<String> tags = const [],
    List<WordFieldMediaItem> media = const [],
  }) {
    if (values.isNotEmpty) {
      fields.add(
        WordFieldItem(
          key: key,
          label: label(key),
          value: values,
          style: style,
          tags: tags,
          media: media,
        ),
      );
    }
  }

  static List<String> _textValues(Object? raw, List<String> keys) {
    final result = <String>[];
    for (final value in raw is List ? raw : [raw]) {
      if (value is String && value.trim().isNotEmpty) {
        result.add(value);
      } else if (value is Map) {
        for (final key in keys) {
          final text = value[key];
          if (text is String && text.trim().isNotEmpty) {
            result.add(text);
            break;
          }
        }
      }
    }
    return result;
  }
}

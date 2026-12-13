import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/lexicon_entry_v2.dart';
import '../models/lexicon_legacy_materialization_v2.dart';
import '../models/lexicon_revision_v2.dart';
import '../models/word_entry.dart';
import '../models/word_field.dart';
import '../repositories/lexicon_user_store_v2.dart';
import 'lexicon_word_projection_v2.dart';

const _materializedFormat = 'lexicon.legacy-materialization.v1';
const _materializedLimit = 16 * 1024 * 1024;

/// The caller supplies verified effective content and the existing study
/// identity. This does not allocate IDs, open databases or merge copied words.
LexiconLegacyMaterializationV2 materializeLexiconLegacyContentV2({
  required LexiconEntryV2 content,
  required LexiconStudyBindingV2 binding,
  required int ordinal,
  required String glossLanguage,
  required LexiconFieldLabelV2 fieldLabel,
  LexiconMediaResolverV2? resolveMedia,
}) {
  LexiconStudyBindingV2.fromJson(binding.toJson());
  if (binding.entryId != content.entryId ||
      ordinal < 1 ||
      !RegExp(r'^[A-Za-z]{2,8}(-[A-Za-z0-9]{1,8})*$').hasMatch(glossLanguage)) {
    throw ArgumentError('Invalid legacy materialization identity or language');
  }
  final bytes = utf8.encode(content.toJson());
  if (bytes.length > 4 * 1024 * 1024) {
    throw const FormatException('Materialized canonical content limit');
  }
  final contentSha = lexiconContentRevisionV2(content.data);
  final meanings = content.glossesFor(glossLanguage);
  if (meanings.isEmpty) {
    throw StateError(
      'Legacy materialization requires the selected gloss language',
    );
  }
  final fields = LexiconWordProjectionV2.presentationFields(
    content,
    glossLanguage,
    fieldLabel,
    (reference) {
      final media = resolveMedia?.call(reference);
      if (media == null) {
        throw StateError('Rollback media requires an explicit resolver');
      }
      return media;
    },
  );
  // Legacy WordEntry.toPayload reconstructs these fields as text; use that
  // representation from the start while retaining original types in evidence.
  const textFields = {
    'meaning',
    'etymology',
    'roots',
    'affixes',
    'variations',
    'memory',
    'story',
  };
  final normalized = _stableMaterializedFields([
    for (final field in fields)
      textFields.contains(field.key)
          ? field.copyWith(value: field.asText())
          : field,
  ]);
  final payload = WordEntryPayload(
    word: _stableMaterializedText(content.lemma),
    fields: normalized,
    entryUid: binding.studyId,
    primaryGloss: _stableMaterializedText(meanings.first),
    schemaVersion: 'wordbook.v1',
    sortIndex: ordinal,
  );
  if (payload.word.isEmpty) {
    throw const FormatException('Empty materialized lemma');
  }
  // An ASCII transport envelope survives the legacy display sanitizer. The
  // encoded document retains JSON types, whitespace inside strings and escapes.
  final evidence = utf8.encode(
    jsonEncode({
      'content': content.data,
      'content_sha256': contentSha,
      'binding': binding.toJson(),
      'gloss_language': glossLanguage,
      'projection_sha256': _materializedProjectionDigest(payload),
    }),
  );
  final envelope = jsonEncode({
    'format': _materializedFormat,
    'encoding': 'base64-json-utf8',
    'sha256': sha256.convert(evidence).toString(),
    'document': base64Encode(evidence),
  });
  if (utf8.encode(envelope).length > _materializedLimit) {
    throw const FormatException('Legacy materialization envelope limit');
  }
  return LexiconLegacyMaterializationV2(
    payload: payload.copyWith(sourcePayloadJson: envelope),
    content: content,
    binding: binding,
    contentSha256: contentSha,
  );
}

/// Only certifies an unmodified materialized legacy projection. After legacy
/// editing the archive is historical evidence, never an automatic current base.
LexiconLegacyMaterializationV2 readLexiconLegacyMaterializationV2({
  required WordEntryPayload payload,
  required int localId,
}) {
  final source = payload.sourcePayloadJson;
  if (source == null || utf8.encode(source).length > _materializedLimit) {
    throw const FormatException('Missing or oversized legacy materialization');
  }
  final envelope = jsonDecode(source);
  if (envelope is! Map ||
      envelope.length != 4 ||
      envelope['format'] != _materializedFormat ||
      envelope['encoding'] != 'base64-json-utf8' ||
      envelope['sha256'] is! String ||
      envelope['document'] is! String) {
    throw const FormatException('Unsupported legacy materialization');
  }
  final bytes = base64Decode(envelope['document'] as String);
  if (base64Encode(bytes) != envelope['document'] ||
      sha256.convert(bytes).toString() != envelope['sha256']) {
    throw const FormatException('Legacy materialization evidence changed');
  }
  final evidence = jsonDecode(utf8.decode(bytes));
  if (evidence is! Map ||
      evidence.length != 5 ||
      !evidence.keys.toSet().containsAll({
        'content',
        'content_sha256',
        'binding',
        'gloss_language',
        'projection_sha256',
      })) {
    throw const FormatException('Invalid legacy materialization document');
  }
  final binding = LexiconStudyBindingV2.fromJson(evidence['binding'] as Map);
  final content = LexiconEntryV2.fromJson(
    Map<String, Object?>.from(evidence['content'] as Map),
  );
  if (utf8.encode(content.toJson()).length > 4 * 1024 * 1024 ||
      evidence['gloss_language'] is! String ||
      content.glossesFor(evidence['gloss_language'] as String).isEmpty) {
    throw const FormatException(
      'Invalid archived content size or gloss language',
    );
  }
  final contentSha = lexiconContentRevisionV2(content.data);
  if (localId != binding.localId ||
      binding.entryId != content.entryId ||
      payload.entryUid != binding.studyId ||
      payload.schemaVersion != 'wordbook.v1' ||
      evidence['content_sha256'] != contentSha ||
      evidence['projection_sha256'] != _materializedProjectionDigest(payload)) {
    throw StateError(
      'Legacy materialization identity or current projection changed',
    );
  }
  return LexiconLegacyMaterializationV2(
    payload: payload,
    content: content,
    binding: binding,
    contentSha256: contentSha,
  );
}

List<WordFieldItem> _stableMaterializedFields(List<WordFieldItem> fields) {
  var current = fields;
  for (var i = 0; i < 8; i++) {
    final next = mergeFieldItems(current);
    if (jsonEncode(next.map((f) => f.toJsonMap()).toList()) ==
        jsonEncode(current.map((f) => f.toJsonMap()).toList())) {
      return List.unmodifiable(next);
    }
    current = next;
  }
  throw const FormatException('Legacy field normalization did not stabilize');
}

String _stableMaterializedText(String text) {
  for (var i = 0; i < 8; i++) {
    final next = sanitizeDisplayText(text);
    if (next == text) return next;
    text = next;
  }
  throw const FormatException('Legacy text normalization did not stabilize');
}

String _materializedProjectionDigest(WordEntryPayload payload) {
  final fields = _stableMaterializedFields(payload.fields).toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  return sha256
      .convert(
        utf8.encode(
          jsonEncode({
            'word': payload.word,
            'entry_uid': payload.entryUid,
            'primary_gloss': payload.primaryGloss ?? '',
            // Legacy storage fills an omitted raw body from the rendered meaning.
            // Explicit subsequent raw-body edits must invalidate the snapshot too.
            'raw_content': payload.rawContent.isEmpty
                ? fields
                          .where((f) => f.key == 'meaning')
                          .firstOrNull
                          ?.asText() ??
                      ''
                : payload.rawContent,
            'ordinal': payload.sortIndex,
            'fields': fields.map((f) => f.toJsonMap()).toList(),
          }),
        ),
      )
      .toString();
}

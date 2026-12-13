import 'dart:convert';

import '../services/learning/reading_generation.dart';
import 'reading_material.dart';
import 'study_sense_snapshot.dart';

typedef ReadingDraftCandidate = ({ReadingMaterial material, String requestKey});

class ReadingDraft {
  ReadingDraft({
    required Iterable<StudySenseSnapshot> targets,
    this.language = 'en',
    this.translationLanguage = '',
    this.genre = ReadingGenre.story,
    this.level = ReadingLevel.basic,
    this.length = ReadingLength.brief,
    this.topic = '',
    this.topicPreset = ReadingTopicPreset.custom,
    this.preview,
    this.previewRequestKey,
    this.candidate,
  }) : targets = List.unmodifiable(targets);

  final List<StudySenseSnapshot> targets;
  final String language, topic;

  /// An empty value follows the interface language.
  final String translationLanguage;
  final ReadingGenre genre;
  final ReadingLevel level;
  final ReadingLength length;
  final ReadingTopicPreset topicPreset;
  final ReadingMaterial? preview;
  final String? previewRequestKey;
  final ReadingDraftCandidate? candidate;

  ReadingDraft copyWith({
    Iterable<StudySenseSnapshot>? targets,
    String? language,
    String? translationLanguage,
    ReadingGenre? genre,
    ReadingLevel? level,
    ReadingLength? length,
    String? topic,
    ReadingTopicPreset? topicPreset,
    ReadingMaterial? preview,
    String? previewRequestKey,
    ReadingDraftCandidate? candidate,
    bool clearCandidate = false,
  }) => ReadingDraft(
    targets: targets ?? this.targets,
    language: language ?? this.language,
    translationLanguage: translationLanguage ?? this.translationLanguage,
    genre: genre ?? this.genre,
    level: level ?? this.level,
    length: length ?? this.length,
    topic: topic ?? this.topic,
    topicPreset: topicPreset ?? this.topicPreset,
    preview: preview ?? this.preview,
    previewRequestKey:
        previewRequestKey ??
        (preview == null || identical(preview, this.preview)
            ? this.previewRequestKey
            : null),
    candidate: clearCandidate ? null : candidate ?? this.candidate,
  );

  ReadingDraft stagePreview(ReadingMaterial material, String requestKey) =>
      preview == null
      ? copyWith(preview: material, previewRequestKey: requestKey)
      : copyWith(candidate: (material: material, requestKey: requestKey));

  ReadingDraft promoteCandidate(ReadingMaterial saved) => copyWith(
    preview: saved,
    previewRequestKey: candidate!.requestKey,
    clearCandidate: true,
  );

  String encode() => jsonEncode({
    'version': 1,
    'targets': [
      for (final target in targets) target.toJson(includeExample: true),
    ],
    'language': language,
    if (translationLanguage.isNotEmpty)
      'translationLanguage': translationLanguage,
    'genre': genre.name,
    'level': level.name,
    'length': length.name,
    'topic': topic,
    if (topicPreset != ReadingTopicPreset.custom)
      'topicPreset': topicPreset.name,
    if (preview != null) 'preview': preview!.encode(),
    if (previewRequestKey != null) 'previewRequestKey': previewRequestKey,
    if (candidate case final pending?)
      'candidate': {
        'material': pending.material.encode(),
        'requestKey': pending.requestKey,
      },
  });

  factory ReadingDraft.decode(String data) {
    final raw = jsonDecode(data);
    if (raw case {
      'version': 1,
      'targets': final List targets,
      'language': final String language,
      'genre': final String genre,
      'level': final String level,
      'length': final String length,
      'topic': final String topic,
    } when isStudyLanguageCode(language) && topic.runes.length <= 160) {
      final translation = switch (raw['translationLanguage']) {
        null => '',
        final String code when isStudyLanguageCode(code) && code != 'und' =>
          code,
        _ => throw const FormatException('Invalid reading draft translation'),
      };
      final presetName = raw['topicPreset'];
      final preset = presetName == null
          ? ReadingTopicPreset.custom
          : ReadingTopicPreset.values.asNameMap()[presetName];
      if (preset == null) {
        throw const FormatException('Invalid reading draft topic preset');
      }
      final preview = raw['preview'];
      if (preview != null && preview is! String) {
        throw const FormatException('Invalid reading draft preview');
      }
      final requestKey = raw['previewRequestKey'];
      if (requestKey != null &&
          (preview == null || !_validRequestKey(requestKey))) {
        throw const FormatException('Invalid reading draft preview request');
      }
      final candidate = switch (raw['candidate']) {
        null => null,
        {'material': final String encoded, 'requestKey': final String key}
            when preview != null && _validRequestKey(key) =>
          (material: ReadingMaterial.decode(encoded), requestKey: key),
        _ => throw const FormatException('Invalid reading draft candidate'),
      };
      return ReadingDraft(
        targets: targets.map(StudySenseSnapshot.fromJson),
        language: language,
        translationLanguage: translation,
        genre: ReadingGenre.values.byName(genre),
        level: ReadingLevel.values.byName(level),
        length: ReadingLength.values.byName(length),
        topic: topic,
        topicPreset: preset,
        preview: preview == null
            ? null
            : ReadingMaterial.decode(preview as String),
        previewRequestKey: requestKey as String?,
        candidate: candidate,
      );
    }
    throw const FormatException('Invalid reading draft');
  }

  static bool _validRequestKey(Object? value) =>
      value is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(value);
}

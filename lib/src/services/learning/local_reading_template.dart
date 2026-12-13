import 'package:uuid/uuid.dart';

import '../../models/reading_material.dart';
import '../../models/study_sense_snapshot.dart';
import 'dictionary_reading.dart';
import 'reading_generation.dart';

part 'local_reading_template_content.dart';

ReadingMaterial? generateLocalReading(ReadingGeneration generation) =>
    _buildTemplate(generation) ?? generateDictionaryReading(generation);

ReadingMaterial? _buildTemplate(ReadingGeneration generation) {
  if (generation.topic.isNotEmpty &&
      generation.topic.toLowerCase() !=
          ReadingTopicPreset.travel.requestValue) {
    return null;
  }
  final language = _templateLanguage(generation.language);
  final scene = _scenes[language]?[generation.genre];
  if (scene == null) return null;

  final vocabulary = _targetMeanings[language]!;
  final words = <String>{};
  for (final target in generation.targets) {
    final word = target.word.toLowerCase();
    final meanings = vocabulary[word];
    if (meanings == null ||
        !RegExp(
          '^(?:$meanings)\$',
          caseSensitive: false,
        ).hasMatch(target.meaning.trim()) ||
        !words.add(word)) {
      return null;
    }
  }

  final standard = generation.length == ReadingLength.standard;
  final advanced = generation.level == ReadingLevel.advanced;
  final passages = [
    scene.opening,
    ...scene.openingDetails,
    if (standard) scene.standard,
    if (advanced) scene.advanced,
  ];
  final translationLanguage = _templateLanguage(generation.translationLanguage);
  final includeTranslations =
      translationLanguage == (language == 'zh' ? 'en' : 'zh');
  final paragraphs = [
    for (final (text, translation) in passages)
      ReadingParagraph(
        _tagTargets(text, generation.targets),
        translation: includeTranslations ? translation : null,
      ),
  ];
  final material = ReadingMaterial(
    id: const Uuid().v4(),
    createdAt: DateTime.now(),
    source: ReadingMaterialSource.template,
    title: scene.title,
    language: generation.language,
    genre: generation.genre,
    translationLanguage: includeTranslations
        ? generation.translationLanguage
        : null,
    targets: generation.targets,
    paragraphs: paragraphs,
    questions: [
      scene.question,
      if (advanced)
        ReadingQuestion(
          scene.challenge.$1,
          scene.challenge.$2,
          paragraphs.length - 1,
        ),
    ],
  );
  return material.coveredTargets.length == generation.targets.length
      ? material
      : null;
}

String _templateLanguage(String code) {
  final normalized = code.toLowerCase();
  return switch (normalized.split('-').first) {
    'zh'
        when !const {
          'zh',
          'zh-cn',
          'zh-hans',
          'zh-hans-cn',
        }.contains(normalized) =>
      '',
    final language => language,
  };
}

List<ReadingSpan> _tagTargets(String text, List<StudySenseSnapshot> targets) {
  final matches = [
    for (final (index, target) in targets.indexed)
      for (final match in studyWordPattern(target.word).allMatches(text))
        (match, index),
  ]..sort((left, right) => left.$1.start.compareTo(right.$1.start));
  final spans = <ReadingSpan>[];
  var cursor = 0;
  for (final (match, index) in matches) {
    if (match.start < cursor) continue;
    if (match.start > cursor) {
      spans.add(ReadingSpan(text.substring(cursor, match.start)));
    }
    spans.add(ReadingSpan(match.group(0)!, target: index));
    cursor = match.end;
  }
  if (cursor < text.length) spans.add(ReadingSpan(text.substring(cursor)));
  return spans;
}

class _ReadingScene {
  const _ReadingScene({
    required this.title,
    required this.opening,
    required this.standard,
    required this.advanced,
    required this.question,
    required this.challenge,
    this.openingDetails = const [],
  });

  final String title;
  final (String, String) opening, standard, advanced, challenge;
  final List<(String, String)> openingDetails;
  final ReadingQuestion question;
}

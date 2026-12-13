import 'package:uuid/uuid.dart';

import '../../models/reading_material.dart';
import '../../models/study_sense_snapshot.dart';
import 'reading_generation.dart';

ReadingMaterial? dictionaryReading(StudySenseSnapshot sense) {
  final example = sense.example;
  if (example == null) return null;
  final spans = <ReadingSpan>[];
  var cursor = 0;
  for (final match in sense.exampleWordPattern.allMatches(example)) {
    if (cursor < match.start) {
      spans.add(ReadingSpan(example.substring(cursor, match.start)));
    }
    spans.add(ReadingSpan(match.group(0)!, target: 0));
    cursor = match.end;
  }
  if (spans.isEmpty) return null;
  if (cursor < example.length) {
    spans.add(ReadingSpan(example.substring(cursor)));
  }
  return ReadingMaterial(
    id: const Uuid().v4(),
    createdAt: DateTime.now(),
    source: ReadingMaterialSource.dictionary,
    title: sense.word,
    language: sense.language,
    targets: [sense],
    paragraphs: [ReadingParagraph(spans)],
  );
}

ReadingMaterial? generateDictionaryReading(ReadingGeneration generation) {
  final examples = [
    for (final (index, sense) in generation.targets.indexed)
      if (dictionaryReading(sense) case final entry?)
        (
          language: entry.language,
          paragraph: ReadingParagraph([
            for (final span in entry.paragraphs.single.spans)
              ReadingSpan(
                span.text,
                target: span.target == null ? null : index,
              ),
          ]),
        ),
  ];
  if (examples.isEmpty) return null;
  final firstLanguage = examples.first.language;
  final sameLanguage = examples.every(
    (example) => example.language.toLowerCase() == firstLanguage.toLowerCase(),
  );
  return ReadingMaterial(
    id: const Uuid().v4(),
    createdAt: DateTime.now(),
    source: ReadingMaterialSource.dictionary,
    title:
        generation.targets
                .map((target) => target.word)
                .join(' / ')
                .runes
                .length >
            160
        ? generation.targets.first.word
        : generation.targets.map((target) => target.word).join(' / '),
    language: sameLanguage ? firstLanguage : 'und',
    targets: generation.targets,
    paragraphs: examples.map((example) => example.paragraph),
  );
}

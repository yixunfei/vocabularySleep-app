import '../../models/reading_material.dart';
import '../../models/study_sense_snapshot.dart';
import '../../models/study_word_forms.dart' show readingInflectedForms;

final _contextLetters = RegExp(r'\p{L}', unicode: true);

ReadingParagraph? findReadingRecallParagraph(
  ReadingMaterial material,
  int targetIndex,
) {
  final word = material.targets[targetIndex].word;
  final forms = {word, ...readingInflectedForms(word, material.language)};
  final candidates = <ReadingParagraph>[];
  for (final paragraph in material.paragraphs) {
    final occurrences = paragraph.spans.where(
      (span) => span.target == targetIndex,
    );
    if (occurrences.isEmpty) continue;
    forms.addAll(occurrences.map((span) => span.text.trim()));
    if (!paragraph.spans.any((span) => span.unverifiedTarget == targetIndex)) {
      candidates.add(paragraph);
    }
  }

  final patterns = forms.map(studyWordPattern).toList();
  for (final paragraph in candidates) {
    final visible = paragraph.spans
        .map((span) => span.target == targetIndex ? ' ' : span.text)
        .join();
    if (_contextLetters.hasMatch(visible) &&
        !patterns.any((pattern) => pattern.hasMatch(visible))) {
      return paragraph;
    }
  }
  return null;
}

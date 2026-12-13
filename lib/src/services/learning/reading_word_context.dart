import '../../models/reading_material.dart';

typedef ReadingWordContext = ({String before, String form, String after});

const _sentenceClosers = r'''[”’»"')\]}）】〕〉》」』]*''';
final _sentenceEnds = RegExp(
  '[。！？｡؟।॥]+$_sentenceClosers'
  '|[.!?]+$_sentenceClosers'
  r'(?=\s|$|[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}])|\r\n?|\n',
  unicode: true,
);
final _joinedAbbreviation = RegExp(
  r'\b(?:Mr|Mrs|Ms|Dr|Prof|Sr|Jr|e\.g|i\.e)\.$',
  caseSensitive: false,
);
final _dottedAbbreviation = RegExp(r'(?:\b[A-Za-z]\.){2,}$');
final _lowercaseContinuation = RegExp(r'^\s*\p{Ll}', unicode: true);

ReadingWordContext? firstReadingWordContext(
  ReadingMaterial material,
  int targetIndex,
) {
  for (final paragraph in material.paragraphs) {
    final index = paragraph.spans.indexWhere(
      (span) => span.target == targetIndex,
    );
    if (index >= 0) return readingWordContextAt(paragraph, index);
  }
  return null;
}

ReadingWordContext readingWordContextAt(
  ReadingParagraph paragraph,
  int spanIndex,
) {
  final text = paragraph.text;
  final form = paragraph.spans[spanIndex].text;
  final start = paragraph.spans
      .take(spanIndex)
      .fold(0, (offset, span) => offset + span.text.length);
  final end = start + form.length;
  var sentenceStart = 0;
  var sentenceEnd = text.length;
  for (final match in _sentenceEnds.allMatches(text)) {
    if (_insideAbbreviation(text, match)) continue;
    if (match.end <= start) {
      sentenceStart = match.end;
    } else if (match.end >= end) {
      sentenceEnd = match.end;
      break;
    }
  }
  return (
    before: text.substring(sentenceStart, start).trimLeft(),
    form: form,
    after: text.substring(end, sentenceEnd).trimRight(),
  );
}

bool _insideAbbreviation(String text, RegExpMatch match) {
  final start = match.start;
  if (!text.startsWith('.', start) || text.startsWith('..', start)) {
    return false;
  }
  final prefix = text.substring(start < 16 ? 0 : start - 16, start + 1);
  return _joinedAbbreviation.hasMatch(prefix) ||
      (_dottedAbbreviation.hasMatch(prefix) &&
          _lowercaseContinuation.hasMatch(text.substring(match.end)));
}

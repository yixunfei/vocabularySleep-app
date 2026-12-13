const _studyWordCharacters =
    r'\p{Script=Latin}\p{Script=Cyrillic}\p{Script=Greek}\p{N}\p{M}\p{Pc}';
final _studyWordStart = RegExp('^[$_studyWordCharacters]', unicode: true);
final _studyWordEnd = RegExp('[$_studyWordCharacters]\$', unicode: true);

RegExp studyWordPattern(String word) {
  // A script change can delimit a borrowed word in unspaced text.
  final start = _studyWordStart.hasMatch(word)
      ? '(?<![$_studyWordCharacters])'
      : '';
  final end = _studyWordEnd.hasMatch(word)
      ? '(?![$_studyWordCharacters])'
      : r'(?!\p{M})';
  return RegExp(
    '$start${RegExp.escape(word)}$end',
    unicode: true,
    caseSensitive: false,
  );
}

RegExp studyExampleWordPattern(String word, String language) {
  final patterns = [
    studyWordPattern(word),
    for (final form in readingInflectedForms(word, language))
      studyWordPattern(form),
  ];
  if (patterns.length == 1) return patterns.single;
  return RegExp(
    patterns.map((pattern) => pattern.pattern).join('|'),
    unicode: true,
    caseSensitive: false,
  );
}

final _englishLemma = RegExp(r'^[a-z]{2,}$');
final _consonantY = RegExp(r'[^aeiou]y$');
final _sibilantEnding = RegExp(r'(?:[sxz]|ch|sh)$');
final _ambiguousPresentEnding = RegExp(r'(?:o|[aeiou]z)$');
final _possibleConsonantDoubling = RegExp(
  r'(?:^|[^aeiou])[aeiou][bdglmnprstz]$',
);
final _keepFinalE = RegExp(r'(?:ee|oe|ye)$');
const _manualPastWithFinalE = {
  'see',
  'flee',
  'lie',
  'have',
  'take',
  'make',
  'give',
  'come',
};

/// Inflections the reading flow can recognize without learner confirmation.
Iterable<String> readingInflectedForms(String word, String language) sync* {
  final lemma = word.toLowerCase();
  if (language.split('-').first.toLowerCase() != 'en' ||
      !_englishLemma.hasMatch(lemma)) {
    return;
  }
  if (lemma == 'be') {
    yield 'being';
    return;
  }
  if (lemma == 'do' || lemma == 'go') {
    yield '${lemma}es';
    yield '${lemma}ing';
    return;
  }
  final stem = lemma.substring(0, lemma.length - 1);
  if (_consonantY.hasMatch(lemma)) {
    yield '${stem}ies';
    yield '${stem}ied';
    yield '${lemma}ing';
    return;
  }
  if (!_ambiguousPresentEnding.hasMatch(lemma)) {
    final ending = _sibilantEnding.hasMatch(lemma) ? 'es' : 's';
    yield '$lemma$ending';
  }
  if (lemma.endsWith('e')) {
    yield switch (lemma) {
      'singe' => 'singeing',
      _ when lemma.endsWith('ie') =>
        '${lemma.substring(0, lemma.length - 2)}ying',
      _ when _keepFinalE.hasMatch(lemma) => '${lemma}ing',
      _ => '${stem}ing',
    };
    if (!_manualPastWithFinalE.contains(lemma)) yield '${lemma}d';
    return;
  }
  // Stress and dialect can change whether the last consonant is doubled.
  if (_possibleConsonantDoubling.hasMatch(lemma) || lemma.endsWith('c')) return;
  yield '${lemma}ing';
  if (!lemma.endsWith('o')) yield '${lemma}ed';
}

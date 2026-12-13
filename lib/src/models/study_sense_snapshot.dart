import 'study_word_forms.dart';
import 'word_entry.dart';

export 'study_word_forms.dart' show studyWordPattern;

/// A selected definition as displayed at the time of study. The local
/// identity stays on-device when a task builds its outgoing payload.
class StudySenseSnapshot {
  const StudySenseSnapshot({
    required this.wordbookId,
    required this.identity,
    required this.senseIndex,
    required this.word,
    required this.meaning,
    this.language = 'und',
    this.example,
    this.sourceName,
    this.wordId,
    this.pinned,
  });

  final int wordbookId;
  final String identity;
  final int senseIndex;
  final String word;
  final String meaning;
  final String language;
  final String? example;
  final String? sourceName;
  final int? wordId;
  final ({String session, String snapshot, int position})? pinned;
  (int, String, int) get key => (wordbookId, identity, senseIndex);

  static List<StudySenseSnapshot> fromEntry(
    WordEntry entry, {
    String language = 'und',
    String? sourceName,
    String? fallbackMeaning,
  }) {
    final meanings = [
      for (final value in entry.primaryMeaningField?.asList() ?? <String>[])
        for (final line in value.split(RegExp(r'[\r\n]+')))
          if (line.trim().isNotEmpty) line.trim(),
    ];
    final manual = fallbackMeaning?.trim();
    final usesManualMeaning =
        meanings.isEmpty && manual != null && manual.isNotEmpty;
    if (usesManualMeaning) meanings.add(manual);
    final word = clipStudyText(entry.word.trim(), 120);
    if (word.isEmpty) return const [];
    // WordEntry examples are entry-level. Only use them when there is one
    // displayed meaning and we can locate the target in the sentence.
    String? example;
    if (meanings.length == 1 && !usesManualMeaning) {
      final examplePattern = studyExampleWordPattern(word, language);
      for (final raw in entry.displayExamples) {
        final candidate = raw.trim();
        if (candidate.runes.length <= 300 &&
            examplePattern.hasMatch(candidate)) {
          example = candidate;
          break;
        }
      }
    }
    return List.unmodifiable([
      for (var index = 0; index < meanings.length; index++)
        StudySenseSnapshot(
          wordbookId: entry.wordbookId,
          identity: entry.stableIdentityKey,
          senseIndex: index,
          word: word,
          meaning: clipStudyText(meanings[index], 600),
          language: language,
          example: example,
          sourceName: sourceName,
          wordId: (entry.id ?? 0) > 0 ? entry.id : null,
        ),
    ]);
  }

  RegExp get exampleWordPattern => studyExampleWordPattern(word, language);

  String? get maskedExample => example?.replaceAll(exampleWordPattern, '…');

  StudySenseSnapshot withManualMeaning(String value) => StudySenseSnapshot(
    wordbookId: wordbookId,
    identity: identity,
    senseIndex: senseIndex,
    word: word,
    meaning: clipStudyText(value.trim(), 600),
    language: language,
    wordId: wordId,
    sourceName: sourceName,
    pinned: pinned,
  );

  StudySenseSnapshot withPinned(
    String session,
    String snapshot,
    int position,
  ) => StudySenseSnapshot(
    wordbookId: wordbookId,
    identity: identity,
    senseIndex: senseIndex,
    word: word,
    meaning: meaning,
    language: language,
    wordId: wordId,
    example: example,
    sourceName: sourceName,
    pinned: (session: session, snapshot: snapshot, position: position),
  );

  Map<String, Object?> toJson({
    bool includeExample = false,
    bool includeSourceName = true,
  }) => {
    'book': wordbookId,
    'identity': identity,
    'sense': senseIndex,
    'word': word,
    'meaning': meaning,
    'language': language,
    if (wordId != null) 'wordId': wordId,
    if (includeExample && example != null) 'example': example,
    if (includeSourceName && sourceName != null) 'sourceName': sourceName,
    if (pinned case final value?)
      'pinned': {
        'session': value.session,
        'snapshot': value.snapshot,
        'position': value.position,
      },
  };

  factory StudySenseSnapshot.fromJson(Object? value) {
    if (value
        case {
          'book': final int book,
          'identity': final String identity,
          'sense': final int sense,
          'word': final String word,
          'meaning': final String meaning,
          'language': final String language,
        }
        when sense >= 0 &&
            identity.trim().isNotEmpty &&
            identity.length <= 2048 &&
            word.trim().isNotEmpty &&
            word.runes.length <= 120 &&
            meaning.trim().isNotEmpty &&
            meaning.runes.length <= 600 &&
            isStudyLanguageCode(language)) {
      final data = value as Map;
      final example = data['example'];
      final sourceName = data['sourceName'];
      final wordId = data['wordId'];
      final pinned = data['pinned'];
      if ((example != null &&
              (example is! String || example.runes.length > 300)) ||
          (sourceName != null &&
              (sourceName is! String ||
                  sourceName.trim().isEmpty ||
                  sourceName.runes.length > 120)) ||
          (wordId != null && (wordId is! int || wordId <= 0))) {
        throw const FormatException('Invalid reading source fields');
      }
      return StudySenseSnapshot(
        wordbookId: book,
        identity: identity,
        senseIndex: sense,
        word: word,
        meaning: meaning,
        language: language,
        wordId: wordId as int?,
        example: example as String?,
        sourceName: sourceName as String?,
        pinned: switch (pinned) {
          null => null,
          {
            'session': final String session,
            'snapshot': final String snapshot,
            'position': final int position,
          }
              when session.isNotEmpty &&
                  session.length <= 128 &&
                  snapshot.isNotEmpty &&
                  snapshot.length <= 128 &&
                  position >= 0 &&
                  position < 50000 =>
            (session: session, snapshot: snapshot, position: position),
          _ => throw const FormatException('Invalid frozen reading source'),
        },
      );
    }
    throw const FormatException('Invalid reading target');
  }
}

bool isStudyLanguageCode(String value) =>
    RegExp(r'^[a-zA-Z]{2,8}(-[a-zA-Z0-9]{1,8})*$').hasMatch(value);

String clipStudyText(String value, int limit) =>
    String.fromCharCodes(value.runes.take(limit));

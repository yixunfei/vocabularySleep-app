part of 'reading_budget_trial.dart';

List<ReadingTrialSample> readingTrialSamples() =>
    [
      _sample(
        'en-river-story',
        'en',
        ReadingGenre.story,
        ReadingLevel.basic,
        'A missed ferry',
        [
          ('bank', 'land beside a river'),
          ('wait', 'stay until something happens'),
          ('arrive', 'reach a place'),
        ],
      ),
      _sample(
        'en-travel-notice',
        'en',
        ReadingGenre.practical,
        ReadingLevel.basic,
        'A station notice with an alternative departure',
        [
          ('transfer', 'change trains during a journey'),
          ('platform', 'the area where passengers board a train'),
        ],
      ),
      _sample(
        'en-class-email',
        'en',
        ReadingGenre.email,
        ReadingLevel.advanced,
        'An email about moving a class to another day',
        [
          ('reschedule', 'move to a different time'),
          ('attachment', 'a file sent with an email'),
          ('confirm', 'state that an arrangement is agreed'),
          ('reply', 'write back with an answer'),
          ('available', 'free at a particular time'),
          ('deadline', 'the latest time to finish'),
        ],
      ),
      _sample(
        'en-instructions',
        'en',
        ReadingGenre.instructions,
        ReadingLevel.advanced,
        'Cleaning a reusable bottle',
        [
          ('rinse', 'wash lightly with clean water'),
          ('lid', 'a cover that fits on a container'),
          ('drain', 'let liquid flow away'),
        ],
      ),
      _sample(
        'ja-reservation',
        'ja',
        ReadingGenre.instructions,
        ReadingLevel.basic,
        '図書館で本を予約する',
        [
          ('予約', 'reserve something ahead of time'),
          ('借りる', 'borrow and return later'),
          ('返す', 'give something back'),
        ],
      ),
      _sample(
        'zh-neighborhood',
        'zh',
        ReadingGenre.story,
        ReadingLevel.advanced,
        '傍晚逛夜市',
        [
          ('热闹', 'lively and full of activity'),
          ('犹豫', 'hesitate before making a decision'),
          ('错过', 'miss an opportunity or event'),
        ],
      ),
      _sample(
        'de-appointment',
        'de',
        ReadingGenre.email,
        ReadingLevel.basic,
        'Einen Arzttermin verschieben',
        [
          ('Termin', 'an appointment set for a particular time'),
          ('verschieben', 'move an event to a different time'),
        ],
      ),
      _sample(
        'es-town-notice',
        'es',
        ReadingGenre.practical,
        ReadingLevel.advanced,
        'Un aviso de la biblioteca municipal',
        [
          ('plazo', 'an allowed period ending at a deadline'),
          ('renovar', 'extend something for another period'),
          ('préstamo', 'the temporary borrowing of an item'),
        ],
      ),
    ];

ReadingTrialSample _sample(
  String id,
  String language,
  ReadingGenre genre,
  ReadingLevel level,
  String topic,
  List<(String, String)> words,
) => (
  id: id,
  generation: ReadingGeneration(
    targets: [
      for (final (index, (word, meaning)) in words.indexed)
        StudySenseSnapshot(
          wordbookId: 0,
          identity: 'trial-$id-$index',
          senseIndex: 0,
          word: word,
          meaning: meaning,
          language: language,
        ),
    ],
    language: language,
    translationLanguage: language == 'en' ? 'zh' : 'en',
    genre: genre,
    level: level,
    length: level == ReadingLevel.basic
        ? ReadingLength.brief
        : ReadingLength.standard,
    topic: topic,
  ),
);

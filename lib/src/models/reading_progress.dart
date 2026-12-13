import 'dart:convert';

import 'reading_material.dart';

enum ReadingStatus { unread, reading, finished }

class ReadingProgress {
  ReadingProgress({
    this.status = ReadingStatus.unread,
    this.paragraph = 0,
    this.openedAt = 0,
    Iterable<int> unfamiliar = const [],
    Iterable<int> translations = const [],
    Iterable<int> answers = const [],
  }) : unfamiliar = Set.unmodifiable(unfamiliar),
       translations = Set.unmodifiable(translations),
       answers = Set.unmodifiable(answers);

  final ReadingStatus status;
  final int paragraph;
  final int openedAt;
  final Set<int> unfamiliar;
  final Set<int> translations;
  final Set<int> answers;

  ReadingProgress copyWith({
    ReadingStatus? status,
    int? paragraph,
    int? openedAt,
    Iterable<int>? unfamiliar,
    Iterable<int>? translations,
    Iterable<int>? answers,
  }) => ReadingProgress(
    status: status ?? this.status,
    paragraph: paragraph ?? this.paragraph,
    openedAt: openedAt ?? this.openedAt,
    unfamiliar: unfamiliar ?? this.unfamiliar,
    translations: translations ?? this.translations,
    answers: answers ?? this.answers,
  );

  String encode() => jsonEncode({
    'status': status.index,
    'paragraph': paragraph,
    'openedAt': openedAt,
    'unfamiliar': unfamiliar.toList()..sort(),
    'translations': translations.toList()..sort(),
    'answers': answers.toList()..sort(),
  });

  factory ReadingProgress.decode(String encoded, ReadingMaterial material) {
    if (encoded.length > 4096) {
      throw const FormatException('Reading progress size');
    }
    final value = jsonDecode(encoded);
    if (value
        case {
          'status': final int status,
          'paragraph': final int paragraph,
          'openedAt': final int openedAt,
          'unfamiliar': final List unfamiliar,
          'translations': final List translations,
          'answers': final List answers,
        }
        when status >= 0 &&
            status < ReadingStatus.values.length &&
            paragraph >= 0 &&
            paragraph < material.paragraphs.length &&
            openedAt >= 0 &&
            openedAt <= 8640000000000000) {
      return ReadingProgress(
        status: ReadingStatus.values[status],
        paragraph: paragraph,
        openedAt: openedAt,
        unfamiliar: _indices(unfamiliar, material.targets.length),
        translations: _indices(translations, material.paragraphs.length),
        answers: _indices(answers, material.questions.length),
      );
    }
    throw const FormatException('Invalid reading progress');
  }

  static List<int> _indices(List values, int length) {
    if (values.length <= length &&
        values.every((v) => v is int && v >= 0 && v < length) &&
        values.toSet().length == values.length) {
      return values.cast<int>();
    }
    throw const FormatException('Invalid reading progress references');
  }
}

typedef ReadingLibraryItem = ({
  String id,
  String digest,
  String title,
  String language,
  ReadingGenre? genre,
  List<String> targetWords,
  ReadingMaterialSource source,
  DateTime createdAt,
  ReadingStatus status,
});

typedef SavedReading = ({
  ReadingMaterial material,
  String title,
  ReadingProgress progress,
});

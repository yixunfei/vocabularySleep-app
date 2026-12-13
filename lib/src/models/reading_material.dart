import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'study_sense_snapshot.dart';

enum ReadingMaterialSource { dictionary, template, online }

enum ReadingGenre { story, practical, email, instructions }

class ReadingMaterial {
  ReadingMaterial({
    required this.id,
    required this.createdAt,
    required this.source,
    required this.title,
    required this.language,
    this.genre,
    this.translationLanguage,
    required Iterable<StudySenseSnapshot> targets,
    required Iterable<ReadingParagraph> paragraphs,
    Iterable<ReadingQuestion> questions = const [],
  }) : targets = List.unmodifiable(targets),
       paragraphs = List.unmodifiable(paragraphs),
       questions = List.unmodifiable(questions);

  static const version = 1;
  static const maxBytes = 24 * 1024;
  static final idPattern = RegExp(
    r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
  );

  final String id;
  final DateTime createdAt;
  final ReadingMaterialSource source;
  final String title;
  final String language;
  final ReadingGenre? genre;
  final String? translationLanguage;
  final List<StudySenseSnapshot> targets;
  final List<ReadingParagraph> paragraphs;
  final List<ReadingQuestion> questions;

  Set<int> get coveredTargets => {
    for (final paragraph in paragraphs)
      for (final span in paragraph.spans)
        if (span.target case final index?) index,
  };

  Map<String, Object?> _content({bool includeSourceName = true}) => {
    'version': version,
    'source': source.name,
    'title': title,
    'language': language,
    if (genre != null) 'genre': genre!.name,
    if (translationLanguage != null) 'translationLanguage': translationLanguage,
    'targets': [
      for (final target in targets)
        target.toJson(includeSourceName: includeSourceName),
    ],
    'paragraphs': paragraphs.map((paragraph) => paragraph.toJson()).toList(),
    'questions': questions.map((question) => question.toJson()).toList(),
  };

  // Wordbook display names can change independently of the reading.
  late final String digest = sha256
      .convert(utf8.encode(jsonEncode(_content(includeSourceName: false))))
      .toString();

  String encode() => jsonEncode({
    'id': id,
    'createdAt': createdAt.toUtc().millisecondsSinceEpoch,
    ..._content(),
  });

  ReadingMaterial withId(String id) => ReadingMaterial(
    id: id,
    createdAt: createdAt,
    source: source,
    title: title,
    language: language,
    genre: genre,
    translationLanguage: translationLanguage,
    targets: targets,
    paragraphs: paragraphs,
    questions: questions,
  );

  factory ReadingMaterial.decode(String encoded) {
    if (encoded.length > maxBytes || utf8.encode(encoded).length > maxBytes) {
      throw const FormatException('Reading material exceeds size limit');
    }
    final value = jsonDecode(encoded);
    if (value
        case {
          'id': final String id,
          'createdAt': final int createdAt,
          'version': version,
          'source': final String source,
          'title': final String title,
          'language': final String language,
          'targets': final List targets,
          'paragraphs': final List paragraphs,
          'questions': final List questions,
        }
        when idPattern.hasMatch(id) &&
            createdAt >= 0 &&
            createdAt <= 8640000000000000 &&
            title.trim().isNotEmpty &&
            title.runes.length <= 160 &&
            isStudyLanguageCode(language) &&
            targets.isNotEmpty &&
            targets.length <= 6 &&
            paragraphs.isNotEmpty &&
            paragraphs.length <= 20 &&
            questions.length <= 2) {
      final body = paragraphs
          .map((p) => ReadingParagraph.decode(p, targets.length))
          .toList();
      if (body.fold(0, (length, p) => length + p.text.runes.length) > 4000) {
        throw const FormatException('Reading body exceeds length limit');
      }
      final genreName = value['genre'];
      final genre = ReadingGenre.values.asNameMap()[genreName];
      final translationLanguage = value['translationLanguage'];
      if ((genreName != null && genre == null) ||
          (translationLanguage != null &&
              (translationLanguage is! String ||
                  !isStudyLanguageCode(translationLanguage) ||
                  !body.any(
                    (p) => p.translation?.trim().isNotEmpty == true,
                  )))) {
        throw const FormatException('Invalid reading material metadata');
      }
      return ReadingMaterial(
        id: id,
        createdAt: DateTime.fromMillisecondsSinceEpoch(createdAt, isUtc: true),
        source: ReadingMaterialSource.values.byName(source),
        title: title,
        language: language,
        genre: genre,
        translationLanguage: translationLanguage as String?,
        targets: targets.map(StudySenseSnapshot.fromJson),
        paragraphs: body,
        questions: questions.map((q) => ReadingQuestion.decode(q, body.length)),
      );
    }
    throw const FormatException('Invalid reading material');
  }
}

class ReadingParagraph {
  ReadingParagraph(Iterable<ReadingSpan> spans, {this.translation})
    : spans = List.unmodifiable(spans);

  final List<ReadingSpan> spans;
  final String? translation;
  String get text => spans.map((span) => span.text).join();

  Map<String, Object?> toJson() => {
    'spans': [for (final span in spans) span.toJson()],
    if (translation != null) 'translation': translation,
  };

  factory ReadingParagraph.decode(Object? value, int targetCount) {
    if (value case {
      'spans': final List spans,
    } when spans.isNotEmpty && spans.length <= 100) {
      final translation = (value as Map)['translation'];
      if (translation != null &&
          (translation is! String || translation.runes.length > 1600)) {
        throw const FormatException('Invalid translation');
      }
      final result = ReadingParagraph(
        spans.map((span) => ReadingSpan.decode(span, targetCount)),
        translation: translation as String?,
      );
      if (result.text.trim().isNotEmpty) return result;
    }
    throw const FormatException('Invalid reading paragraph');
  }
}

class ReadingSpan {
  const ReadingSpan(this.text, {this.target, this.unverifiedTarget});

  final String text;
  final int? target;
  final int? unverifiedTarget;

  Map<String, Object?> toJson() => {
    'text': text,
    if (target != null) 'target': target,
    if (unverifiedTarget != null) 'unverifiedTarget': unverifiedTarget,
  };

  factory ReadingSpan.decode(Object? value, int targetCount) {
    if (value case {'text': final String text} when text.isNotEmpty) {
      final target = (value as Map)['target'];
      final unverified = value['unverifiedTarget'];
      final reference = target ?? unverified;
      if (reference == null) return ReadingSpan(text);
      if (reference is int &&
          reference >= 0 &&
          reference < targetCount &&
          (target == null || unverified == null) &&
          text.trim().isNotEmpty &&
          text.runes.length <= 120) {
        return ReadingSpan(
          text,
          target: target as int?,
          unverifiedTarget: unverified as int?,
        );
      }
    }
    throw const FormatException('Invalid reading span');
  }
}

class ReadingQuestion {
  const ReadingQuestion(this.prompt, this.answer, this.evidence)
    : _additionalEvidence = const [];

  ReadingQuestion.withAdditionalEvidence(
    this.prompt,
    this.answer,
    this.evidence,
    Iterable<int> additionalEvidence,
  ) : _additionalEvidence = List.unmodifiable(additionalEvidence);

  final String prompt;
  final String answer;
  final int evidence;
  final List<int> _additionalEvidence;

  bool get hasMultipleEvidence => _additionalEvidence.isNotEmpty;

  Iterable<int> get evidenceParagraphs sync* {
    yield evidence;
    yield* _additionalEvidence;
  }

  Map<String, Object?> toJson() => {
    'prompt': prompt,
    'answer': answer,
    'evidence': evidence,
    if (hasMultipleEvidence) 'additionalEvidence': _additionalEvidence,
  };

  factory ReadingQuestion.decode(Object? value, int paragraphCount) {
    if (value
        case {
          'prompt': final String prompt,
          'answer': final String answer,
          'evidence': final int evidence,
        }
        when evidence >= 0 &&
            evidence < paragraphCount &&
            prompt.trim().isNotEmpty &&
            prompt.runes.length <= 500 &&
            answer.trim().isNotEmpty &&
            answer.runes.length <= 600) {
      if (!value.containsKey('additionalEvidence')) {
        return ReadingQuestion(prompt, answer, evidence);
      }
      final additional = value['additionalEvidence'];
      if (additional is List &&
          additional.isNotEmpty &&
          additional.length < paragraphCount) {
        final seen = {evidence};
        final paragraphs = <int>[];
        for (final index in additional) {
          if (index is! int ||
              index < 0 ||
              index >= paragraphCount ||
              !seen.add(index)) {
            throw const FormatException('Invalid reading question evidence');
          }
          paragraphs.add(index);
        }
        return ReadingQuestion.withAdditionalEvidence(
          prompt,
          answer,
          evidence,
          paragraphs,
        );
      }
    }
    throw const FormatException('Invalid reading question');
  }
}

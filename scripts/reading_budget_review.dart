import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_generation.dart';

import 'reading_budget_trial.dart'
    show readingTrialBudgets, readingTrialReportFormat;

part 'reading_budget_review_scores.dart';

const _manifestFormat = 'reading.blind-review-manifest.v1';
const _scoresFormat = 'reading.blind-review-scores.v1';
const _json = JsonEncoder.withIndent('  ');

void main(List<String> args) {
  try {
    if (args case ['--prepare', final report, final output]) {
      _prepare(_BudgetReport.read(File(report)), Directory(output));
      return;
    }
    if (args case ['--merge', final report, final manifest, final scores]) {
      stdout.writeln(
        _json.convert(
          _merge(
            _BudgetReport.read(File(report)),
            jsonDecode(File(manifest).readAsStringSync()),
            jsonDecode(File(scores).readAsStringSync()),
          ),
        ),
      );
      return;
    }
    stderr.writeln(
      '''
Usage:
  dart run scripts/reading_budget_review.dart --prepare report.json new-directory
  dart run scripts/reading_budget_review.dart --merge report.json manifest.json scores.json''',
    );
    exitCode = 64;
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exitCode = 65;
  } on FileSystemException catch (error) {
    stderr.writeln(error);
    exitCode = 74;
  }
}

typedef _TrialKey = (String, int);
typedef _Candidate = ({
  ReadingMaterial material,
  String topic,
  int removedQuestions,
});

final class _BudgetReport {
  _BudgetReport(this.sha, this.summaries, this.candidates);

  final String sha;
  final Map<int, Map<String, Object?>> summaries;
  final Map<_TrialKey, _Candidate> candidates;

  factory _BudgetReport.read(File file) {
    final bytes = file.readAsBytesSync();
    final report = jsonDecode(utf8.decode(bytes));
    if (report case {
      'format': readingTrialReportFormat,
      'sampleInputs': final Map inputs,
      'attempts': final List attempts,
      'summary': final Map summary,
    } when inputs.isNotEmpty) {
      final samples = {
        for (final entry in inputs.entries)
          entry.key as String: _readGeneration(entry.value),
      };
      final seen = <_TrialKey>{};
      final candidates = <_TrialKey, _Candidate>{};
      for (final attempt in attempts) {
        if (attempt
            case {
              'sample': final String sample,
              'budget': final int budget,
              'outcome': final String outcome,
              'passage': final Object? passage,
            }
            when readingTrialBudgets.contains(budget) &&
                samples.containsKey(sample)) {
          final key = (sample, budget);
          if (!seen.add(key)) {
            throw const FormatException(
              'The same sample and budget occur twice.',
            );
          }
          if (outcome == 'decoded') {
            final generation = samples[sample]!;
            final material = generation.decode(jsonEncode(passage));
            final questions = (passage as Map)['questions'] as List;
            candidates[key] = (
              material: material,
              topic: generation.topic,
              removedQuestions: questions.length - material.questions.length,
            );
          }
        } else {
          throw const FormatException('Invalid reading comparison attempt.');
        }
      }
      if (seen.length != samples.length * readingTrialBudgets.length) {
        throw const FormatException(
          'A sample is missing one or both budget attempts.',
        );
      }
      final summaries = <int, Map<String, Object?>>{};
      for (final budget in readingTrialBudgets) {
        final bucket = summary['$budget'];
        final count = candidates.keys.where((key) => key.$2 == budget).length;
        if (bucket is! Map ||
            bucket['attempts'] != samples.length ||
            bucket['decodedPassages'] != count) {
          throw const FormatException(
            'Budget totals differ from the attempts.',
          );
        }
        summaries[budget] = Map<String, Object?>.from(bucket);
      }
      return _BudgetReport(
        sha256.convert(bytes).toString(),
        summaries,
        candidates,
      );
    }
    throw const FormatException(
      'Use a reading comparison report containing the original sample inputs.',
    );
  }
}

ReadingGeneration _readGeneration(Object? value) {
  if (value case {
    'version': ReadingMaterial.version,
    'language': final String language,
    'translationLanguage': final String translation,
    'genre': final String genreName,
    'level': final String levelName,
    'length': final String lengthName,
    'targets': final List rows,
  }) {
    final genre = ReadingGenre.values.asNameMap()[genreName];
    final level = ReadingLevel.values.asNameMap()[levelName];
    final length = ReadingLength.values.asNameMap()[lengthName];
    final topic = (value as Map)['topic'] ?? '';
    if (genre != null && level != null && length != null && topic is String) {
      final targets = <StudySenseSnapshot>[];
      for (final (index, row) in rows.indexed) {
        if (row
            case {
              'id': final int id,
              'word': final String word,
              'meaning': final String meaning,
            }
            when id == index &&
                word.trim().isNotEmpty &&
                meaning.trim().isNotEmpty) {
          targets.add(
            StudySenseSnapshot(
              wordbookId: 0,
              identity: 'review-target-$index',
              senseIndex: 0,
              word: word,
              meaning: meaning,
              language: language,
            ),
          );
        } else {
          throw const FormatException('Invalid target in the original sample.');
        }
      }
      try {
        return ReadingGeneration(
          targets: targets,
          language: language,
          translationLanguage: translation,
          genre: genre,
          level: level,
          length: length,
          topic: topic,
        );
      } on ArgumentError {
        throw const FormatException(
          'Invalid language or target count in the original sample.',
        );
      }
    }
  }
  throw const FormatException('Invalid original sample inputs.');
}

void _prepare(_BudgetReport report, Directory output) {
  final entries = report.candidates.entries.toList()..shuffle(Random.secure());
  final cards = {
    for (final (index, entry) in entries.indexed)
      'R${(index + 1).toString().padLeft(2, '0')}': entry,
  };
  final packet = const Uuid().v4();
  final reviewer = StringBuffer('''
# 阅读材料盲审

审稿包 $packet

逐篇对照目标义项和段号。在 `scores.json` 将每项 `null` 改为 `true` 或 `false`，并在 `evidence` 填写实际词形、所在原句与用义，或说明缺失、错义。理解题填写支持完整答案的原句。多段题应核对标注的各段，证据不足时注明原因。保留未评字段的 `null`。

`natural` 检查连贯与语言自然度。`taskFulfilled` 检查单词微情景是否足以辨义、多词故事是否有至少两个目标词共同推动事件，或实用材料是否提供足够信息来完成真实任务。`noMisleadingContent` 检查是否有误导。若稿件有译文，填写 `translationAccurate`。可用 `notes` 补充判断。
''');
  for (final entry in cards.entries) {
    reviewer.write(_renderCard(entry.key, entry.value.value));
  }
  final manifest = {
    'format': _manifestFormat,
    'packet': packet,
    'reportSha256': report.sha,
    'cards': {
      for (final entry in cards.entries)
        entry.key: {'sample': entry.value.key.$1, 'budget': entry.value.key.$2},
    },
  };
  final scores = {
    'format': _scoresFormat,
    'packet': packet,
    'reviews': [
      for (final entry in cards.entries)
        _scoreTemplate(entry.key, entry.value.value),
    ],
  };
  if (output.existsSync()) {
    throw const FormatException(
      'Choose a new output directory for the review packet.',
    );
  }
  output.createSync();
  for (final (name, contents) in [
    ('reviewer.md', reviewer.toString()),
    ('scores.json', '${_json.convert(scores)}\n'),
    ('manifest.json', '${_json.convert(manifest)}\n'),
  ]) {
    final file = File(path.join(output.path, name))
      ..createSync(exclusive: true);
    file.writeAsStringSync(contents, flush: true);
  }
}

String _renderCard(String id, _Candidate candidate) {
  final material = candidate.material;
  final body = StringBuffer()
    ..writeln('标题 ${material.title}')
    ..writeln('主题 ${candidate.topic}');
  body.writeln('\n目标义项');
  for (final (index, target) in material.targets.indexed) {
    body.writeln('${index + 1}. ${target.word} · ${target.meaning}');
  }
  body.writeln('\n正文');
  for (final (index, paragraph) in material.paragraphs.indexed) {
    body.writeln('[${index + 1}] ${paragraph.text}');
    final translation = paragraph.translation;
    if (translation != null && translation.trim().isNotEmpty) {
      body.writeln('译文 $translation');
    }
  }
  if (material.questions.isNotEmpty) body.writeln('\n理解题');
  for (final (index, question) in material.questions.indexed) {
    final paragraphs = question.evidenceParagraphs.map((index) => index + 1);
    body
      ..writeln('${index + 1}. ${question.prompt}')
      ..writeln('参考答案 ${question.answer}')
      ..writeln('标注证据 第 ${paragraphs.join('、')} 段');
  }
  if (candidate.removedQuestions > 0) {
    body.writeln('\n原稿有 ${candidate.removedQuestions} 道题未通过应用的题目格式或证据段校验。');
  }
  final text = body.toString();
  final fence =
      '`' *
      RegExp(r'`+').allMatches(text).fold(3, (length, match) {
        return max(length, match.end - match.start + 1);
      });
  final translation = material.translationLanguage;
  final language = translation == null
      ? material.language
      : '${material.language} → $translation';
  final genre = switch (material.genre) {
    ReadingGenre.story => '故事',
    ReadingGenre.practical => '实用通知',
    ReadingGenre.email => '邮件',
    ReadingGenre.instructions => '说明',
    null => throw StateError('The original sample has no genre'),
  };
  return '\n## $id\n\n$language · $genre\n\n${fence}text\n$text$fence\n';
}

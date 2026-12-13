part of 'reading_budget_review.dart';

List<String> _scoreFlags(ReadingMaterial material) => [
  'natural',
  'taskFulfilled',
  'noMisleadingContent',
  if (material.translationLanguage != null) 'translationAccurate',
];

Map<String, Object?> _scoreTemplate(String id, _Candidate candidate) {
  final material = candidate.material;
  List<Map<String, Object?>> items(int count) => [
    for (var index = 1; index <= count; index++)
      {'number': index, 'pass': null, 'evidence': ''},
  ];
  return {
    'id': id,
    'targets': items(material.targets.length),
    'questions': items(material.questions.length),
    for (final flag in _scoreFlags(material)) flag: null,
    'notes': '',
  };
}

Map<String, Object?> _merge(
  _BudgetReport report,
  Object? manifest,
  Object? scores,
) {
  if (manifest case {
    'format': _manifestFormat,
    'packet': final String packet,
    'reportSha256': final String sha,
    'cards': final Map cards,
  } when sha == report.sha && cards.length == report.candidates.length) {
    final keys = <String, _TrialKey>{};
    final seen = <_TrialKey>{};
    for (final entry in cards.entries) {
      if (entry case MapEntry(
        key: final String id,
        value: {'sample': final String sample, 'budget': final int budget},
      )) {
        final key = (sample, budget);
        if (report.candidates.containsKey(key) && seen.add(key)) {
          keys[id] = key;
          continue;
        }
      }
      throw const FormatException(
        'The manifest does not match the decoded passages.',
      );
    }
    final rows = _readReviews(packet, keys.keys.toSet(), scores);
    final reviewed = [
      for (final entry in keys.entries)
        (
          id: entry.key,
          key: entry.value,
          score: rows[entry.key],
          passed: _reviewedPass(
            report.candidates[entry.value]!,
            rows[entry.key],
          ),
        ),
    ];
    return {
      'format': 'reading.blind-review-report.v1',
      'packet': packet,
      'reportSha256': sha,
      'summary': {
        for (final budget in readingTrialBudgets)
          '$budget': _summarizeReviews(report.summaries[budget]!, [
            for (final row in reviewed)
              if (row.key.$2 == budget) row.passed,
          ]),
      },
      'reviews': [
        for (final row in reviewed)
          {
            'id': row.id,
            'sample': row.key.$1,
            'budget': row.key.$2,
            'status': switch (row.passed) {
              true => 'passed',
              false => 'failed',
              null => 'pending',
            },
            'removedQuestions': report.candidates[row.key]!.removedQuestions,
            'score': row.score,
          },
      ],
    };
  }
  throw const FormatException(
    'The manifest does not match the original comparison report.',
  );
}

Map<String, Map> _readReviews(String packet, Set<String> ids, Object? scores) {
  if (scores case {
    'format': _scoresFormat,
    'packet': final String caseId,
    'reviews': final List rows,
  } when caseId == packet) {
    final reviews = <String, Map>{};
    for (final row in rows) {
      if (row case {
        'id': final String id,
      } when ids.contains(id) && !reviews.containsKey(id)) {
        reviews[id] = row;
      } else {
        throw const FormatException(
          'A score has an unknown or duplicate review number.',
        );
      }
    }
    return reviews;
  }
  throw const FormatException(
    'These scores belong to a different review packet.',
  );
}

bool? _reviewedPass(_Candidate candidate, Map? row) {
  if (row == null) return null;
  final material = candidate.material;
  final judgments = <bool?>[
    for (final flag in _scoreFlags(material)) _readDecision(row[flag]),
    ..._readEvidence(row['targets'], material.targets.length),
    ..._readEvidence(row['questions'], material.questions.length),
  ];
  if (judgments.contains(null)) return null;
  return candidate.removedQuestions == 0 &&
      judgments.every((value) => value == true);
}

bool? _readDecision(Object? value) {
  if (value == null || value is bool) return value as bool?;
  throw const FormatException('Use true, false or null for a review judgment.');
}

List<bool?> _readEvidence(Object? value, int count) {
  final judgments = List<bool?>.filled(count, null);
  if (value == null) return judgments;
  if (value is! List) {
    throw const FormatException('Expected numbered evidence items.');
  }
  final seen = <int>{};
  for (final item in value) {
    if (item case {
      'number': final int number,
    } when number > 0 && number <= count && seen.add(number)) {
      final decision = _readDecision(item['pass']);
      final evidence = item['evidence'];
      if (evidence != null && evidence is! String) {
        throw const FormatException(
          'Evidence must be a text quotation or explanation.',
        );
      }
      if (evidence is String && evidence.trim().isNotEmpty) {
        judgments[number - 1] = decision;
      }
    } else {
      throw const FormatException(
        'An evidence item has an unknown or duplicate number.',
      );
    }
  }
  return judgments;
}

Map<String, Object?> _summarizeReviews(
  Map<String, Object?> base,
  List<bool?> decisions,
) {
  final pending = decisions.where((value) => value == null).length;
  final passed = decisions.where((value) => value == true).length;
  final cost = base['completeEstimatedUsd'];
  return {
    ...base,
    'validReviews': decisions.length - pending,
    'reviewPassed': passed,
    'reviewPending': pending,
    'estimatedUsdPerAcceptedPassage': pending == 0 && passed > 0 && cost is num
        ? cost / passed
        : null,
  };
}

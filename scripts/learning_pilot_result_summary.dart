part of 'learning_pilot_results.dart';

typedef _TutorPair = ({
  String participant,
  int assignment,
  int pair,
  _Balance balance,
  _TutorRecord baseline,
  _TutorRecord candidate,
});
typedef _ReadingPair = ({
  String participant,
  int assignment,
  _ReadingRecord review,
  _ReadingRecord reading,
});

_Json _summarize(List<_Participant> participants) {
  final tutoring = [for (final person in participants) ...person.tutoring];
  final reading = [for (final person in participants) ...person.reading];
  final tutorPairs = participants.expand(_tutorPairs).toList();
  final readingPairs = participants.map(_readingPair).toList();
  return {
    'format': _summaryFormat,
    'participantsRegistered': participants.length,
    'participantsWithTutoringStarted': participants
        .where(
          (person) => person.tutoring.any((row) => row.status?.started == true),
        )
        .length,
    'participantsWithReadingStarted': participants
        .where(
          (person) => person.reading.any((row) => row.status?.started == true),
        )
        .length,
    'participants': [
      for (final person in participants)
        {
          'id': person.id,
          'assignment': person.assignment,
          'environment': person.environment,
        },
    ],
    'tutoring': {
      'byBuildAndType': {
        for (final build in _Build.values)
          build.name: {
            for (final type in _TutorType.values)
              type.name: _tutorSummary(
                tutoring.where(
                  (row) =>
                      row.slot.build == build &&
                      _taskType(row.slot.task) == type,
                ),
              ),
          },
      },
      'byTaskPair': [
        for (var pair = 1; pair <= 6; pair++)
          {
            'tasks': [pair * 2 - 1, pair * 2],
            'type': _taskType(pair * 2).name,
            'byPrecheck': {
              for (final balance in _Balance.values)
                balance.name: _tutorPairSummary(
                  tutorPairs.where(
                    (item) => item.pair == pair && item.balance == balance,
                  ),
                ),
            },
          },
      ],
      'rawPairs': [
        for (final pair in tutorPairs)
          {
            'participant': pair.participant,
            'assignment': pair.assignment,
            'pair': pair.pair,
            'precheck': pair.balance.name,
            'baseline': _tutorRaw(pair.baseline),
            'candidate': _tutorRaw(pair.candidate),
          },
      ],
      'nonCompletion': [
        for (final person in participants)
          for (final item in person.tutoring)
            if (_nonCompletion(item.status))
              {
                'participant': person.id,
                ..._tutorSlotJson(item.slot),
                'status': item.status!.name,
                'reason': item.reason,
              },
      ],
    },
    'reading': {
      'byCondition': {
        for (final condition in _Condition.values)
          condition.name: _readingSummary(
            reading.where((row) => row.slot.condition == condition),
          ),
      },
      'byGroupConditionAndOrder': [
        for (final group in _wordGroups.keys)
          for (final condition in _Condition.values)
            for (final order in [1, 2])
              {
                'group': group,
                'condition': condition.name,
                'order': order,
                ..._readingSummary(
                  reading.where(
                    (row) =>
                        row.slot.group == group &&
                        row.slot.condition == condition &&
                        row.slot.order == order,
                  ),
                ),
              },
      ],
      'paired': _readingPairSummary(readingPairs),
      'pairedByAssignment': {
        for (var assignment = 1; assignment <= 4; assignment++)
          '$assignment': _readingPairSummary(
            readingPairs.where((row) => row.assignment == assignment),
          ),
      },
      'rawPairs': [
        for (final pair in readingPairs)
          {
            'participant': pair.participant,
            'assignment': pair.assignment,
            'review': _readingRaw(pair.review),
            'reading': _readingRaw(pair.reading),
          },
      ],
      'nonCompletion': [
        for (final person in participants)
          for (final row in person.reading)
            if (_nonCompletion(row.status))
              {
                'participant': person.id,
                ..._readingSlotJson(row.slot),
                'status': row.status!.name,
                'reason': row.reason,
              },
      ],
      'followUpMissing': [
        for (final person in participants)
          for (final row in person.reading)
            if (row.followUp.status != null &&
                _wordScore(row.followUp.words) == null)
              {
                'participant': person.id,
                ..._readingSlotJson(row.slot),
                'status': row.followUp.status!.name,
                'reason': row.followUp.reason,
                'wordsWithoutScore': [
                  for (final word in row.followUp.words.entries)
                    if (word.value == null) word.key,
                ],
              },
      ],
    },
  };
}

Iterable<_TutorPair> _tutorPairs(_Participant person) sync* {
  final tasks = {for (final row in person.tutoring) row.slot.task: row};
  for (var pair = 1; pair <= 6; pair++) {
    final first = tasks[pair * 2 - 1]!;
    final second = tasks[pair * 2]!;
    final firstBaseline = first.slot.build == _Build.baseline;
    yield (
      participant: person.id,
      assignment: person.assignment,
      pair: pair,
      balance: _comparePrechecks(first, second),
      baseline: firstBaseline ? first : second,
      candidate: firstBaseline ? second : first,
    );
  }
}

_Balance _comparePrechecks(_TutorRecord first, _TutorRecord second) {
  _Familiarity? actual(_TutorRecord row) =>
      row.replacement == null ? row.precheck : row.replacement!.precheck;
  final a = actual(first);
  final b = actual(second);
  if (a == null ||
      b == null ||
      a == _Familiarity.unsure ||
      b == _Familiarity.unsure) {
    return _Balance.unverified;
  }
  return a == b ? _Balance.balanced : _Balance.imbalanced;
}

_ReadingPair _readingPair(_Participant person) {
  final readsFirst = person.reading.first.slot.condition == _Condition.reading;
  return (
    participant: person.id,
    assignment: person.assignment,
    review: person.reading[readsFirst ? 1 : 0],
    reading: person.reading[readsFirst ? 0 : 1],
  );
}

bool _nonCompletion(_Status? status) =>
    status != null && status != _Status.completed;

_Json _attendance(Iterable<_Status?> rows) {
  final counts = <_Status?, int>{};
  for (final status in rows) {
    counts.update(status, (count) => count + 1, ifAbsent: () => 1);
  }
  int count(_Status? status) => counts[status] ?? 0;
  return {
    'assigned': rows.length,
    'unrecorded': count(null),
    'notStarted': count(_Status.notStarted),
    'started': rows.length - count(null) - count(_Status.notStarted),
    'completed': count(_Status.completed),
    'timedOut': count(_Status.timedOut),
    'interrupted': count(_Status.interrupted),
  };
}

_Json _tutorSummary(Iterable<_TutorRecord> rows) {
  final started = rows.where((row) => row.status?.started == true).toList();
  final completed = started.where((row) => row.status == _Status.completed);
  final assisted = started.where((row) => row.hostHint == 1);
  return {
    ..._attendance(rows.map((row) => row.status)),
    'unpromptedAccess': _binary(started.map((row) => row.unpromptedAccess)),
    'independentPass': _binary(started.map((row) => row.independentPass)),
    'hostHint': _binary(started.map((row) => row.hostHint)),
    'assistedPass': _binary(assisted.map((row) => row.assistedPass)),
    'firstAccessSeconds': _samples(
      started.map((row) => row.firstAccessSeconds),
    ),
    'completionSeconds': _samples(
      completed.map((row) => row.completionSeconds),
    ),
    'extraActions': _samples(started.map((row) => row.extraActions)),
  };
}

_Json _tutorPairSummary(Iterable<_TutorPair> rows) {
  final completed = rows
      .where(
        (row) =>
            row.baseline.status == _Status.completed &&
            row.candidate.status == _Status.completed,
      )
      .toList();
  _Json compare(num? Function(_TutorRecord) value) => _paired(
    completed.map((row) => (value(row.baseline), value(row.candidate))),
  );
  return {
    'assignedPairs': rows.length,
    'bothCompleted': completed.length,
    'unpromptedAccess': compare((row) => row.unpromptedAccess),
    'independentPass': compare((row) => row.independentPass),
    'firstAccessSeconds': compare((row) => row.firstAccessSeconds),
    'completionSeconds': compare((row) => row.completionSeconds),
    'extraActions': compare((row) => row.extraActions),
  };
}

_Json _tutorRaw(_TutorRecord row) => {
  ..._tutorSlotJson(row.slot),
  'status': row.status?.name,
  'precheck': row.precheck?.name,
  if (row.replacement case final replacement?)
    'replacement': {
      'stimulus': replacement.stimulus,
      'precheck': replacement.precheck?.name,
    },
  'unpromptedAccess': row.unpromptedAccess,
  'independentPass': row.independentPass,
  'hostHint': row.hostHint,
  'assistedPass': row.assistedPass,
  'firstAccessSeconds': row.firstAccessSeconds,
  'completionSeconds': row.completionSeconds,
  'extraActions': row.extraActions,
  if (_taskType(row.slot.task) == _TutorType.replay) 'replay': row.replay,
};

_Json _readingSummary(Iterable<_ReadingRecord> rows) {
  final started = rows.where((row) => row.status?.started == true).toList();
  final completed = started.where((row) => row.status == _Status.completed);
  final attended = started.where(
    (row) => row.followUp.status == _FollowUpState.attended,
  );
  return {
    ..._attendance(rows.map((row) => row.status)),
    'immediateScore': _samples(
      started.map((row) => _wordScore(row.immediateWords)),
    ),
    'completeRelation': _samples(started.map((row) => row.completeRelation)),
    'delayedScore': _samples(
      attended.map((row) => _wordScore(row.followUp.words)),
    ),
    'totalSeconds': _samples(completed.map((row) => row.totalSeconds)),
    'studySeconds': _samples(completed.map((row) => row.studySeconds)),
    'followUp': {
      'attended': attended.length,
      'missed': started
          .where((row) => row.followUp.status == _FollowUpState.missed)
          .length,
      'unrecorded': started.where((row) => row.followUp.status == null).length,
      'incompleteWordScores': attended
          .where((row) => _wordScore(row.followUp.words) == null)
          .length,
      'actualHours': _samples(attended.map((row) => row.followUp.hours)),
    },
  };
}

_Json _readingPairSummary(Iterable<_ReadingPair> rows) {
  final completed = rows
      .where(
        (row) =>
            row.review.status == _Status.completed &&
            row.reading.status == _Status.completed,
      )
      .toList();
  _Json compare(num? Function(_ReadingRecord) value) =>
      _paired(completed.map((row) => (value(row.review), value(row.reading))));
  return {
    'assignedPairs': rows.length,
    'bothCompleted': completed.length,
    'immediateScore': compare((row) => _wordScore(row.immediateWords)),
    'completeRelation': compare((row) => row.completeRelation),
    'delayedScore': compare((row) => _wordScore(row.followUp.words)),
    'totalSeconds': compare((row) => row.totalSeconds),
    'studySeconds': compare((row) => row.studySeconds),
  };
}

_Json _readingRaw(_ReadingRecord row) => {
  ..._readingSlotJson(row.slot),
  'status': row.status?.name,
  'totalSeconds': row.totalSeconds,
  'studySeconds': row.studySeconds,
  'immediateWords': row.immediateWords,
  'immediateScore': _wordScore(row.immediateWords),
  'completeRelation': row.completeRelation,
  'followUp': {
    'status': row.followUp.status?.name,
    'hours': row.followUp.hours,
    'words': row.followUp.words,
    'score': _wordScore(row.followUp.words),
  },
};

int? _wordScore(Map<String, int?> words) {
  final scores = words.values.whereType<int>().toList();
  return scores.length == words.length ? scores.reduce((a, b) => a + b) : null;
}

_Json _binary(Iterable<int?> values) {
  var passed = 0, observed = 0, denominator = 0;
  for (final value in values) {
    denominator++;
    if (value == null) continue;
    observed++;
    passed += value;
  }
  return {
    'passed': passed,
    'denominator': denominator,
    'unscored': denominator - observed,
  };
}

_Json _samples(Iterable<num?> values) {
  var count = 0;
  num sum = 0;
  for (final value in values.whereType<num>()) {
    count++;
    sum += value;
  }
  return {
    'n': count,
    'sum': count == 0 ? null : sum,
    'mean': count == 0 ? null : sum / count,
  };
}

_Json _paired(Iterable<(num?, num?)> values) {
  final observed = [
    for (final (reference, treatment) in values)
      if (reference != null && treatment != null) (reference, treatment),
  ];
  final differences = observed.map((row) => row.$2 - row.$1).toList();
  return {
    'n': observed.length,
    'reference': _samples(observed.map((row) => row.$1)),
    'treatment': _samples(observed.map((row) => row.$2)),
    'difference': _samples(differences),
    'treatmentHigher': differences.where((value) => value > 0).length,
    'equal': differences.where((value) => value == 0).length,
    'treatmentLower': differences.where((value) => value < 0).length,
  };
}

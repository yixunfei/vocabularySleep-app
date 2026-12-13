part of 'learning_pilot_results.dart';

typedef _Json = Map<String, Object?>;

enum _Build { baseline, candidate }

enum _TutorType { transfer, correction, replay }

enum _Condition { reading, review }

enum _Balance { balanced, imbalanced, unverified }

enum _Familiarity { familiar, unfamiliar, unsure }

enum _FollowUpState { attended, missed }

enum _Status {
  notStarted,
  completed,
  timedOut,
  interrupted;

  bool get started => this != notStarted;
}

typedef _TutorSlot = ({int task, int round, int order, _Build build});
typedef _ReadingSlot = ({String group, int order, _Condition condition});
typedef _Replacement = ({String stimulus, _Familiarity? precheck});
typedef _TutorRecord = ({
  _TutorSlot slot,
  _Status? status,
  _Familiarity? precheck,
  _Replacement? replacement,
  int? unpromptedAccess,
  int? independentPass,
  int? hostHint,
  int? assistedPass,
  num? firstAccessSeconds,
  num? completionSeconds,
  int? extraActions,
  List<_Json>? replay,
  String? reason,
});
typedef _FollowUp = ({
  _FollowUpState? status,
  num? hours,
  Map<String, int?> words,
  String? reason,
});
typedef _ReadingRecord = ({
  _ReadingSlot slot,
  _Status? status,
  num? totalSeconds,
  num? studySeconds,
  Map<String, int?> immediateWords,
  int? completeRelation,
  _FollowUp followUp,
  String? reason,
});
typedef _Participant = ({
  String id,
  int assignment,
  _Json environment,
  List<_TutorRecord> tutoring,
  List<_ReadingRecord> reading,
});

const _wordGroups = {
  'X': ['platform', 'delay', 'announce'],
  'Y': ['counter', 'receipt', 'refund'],
};
const _environmentFields = [
  'baselineBuild',
  'candidateBuild',
  'device',
  'viewport',
  'textScale',
  'uiLanguage',
  'aiMode',
  'inputMethod',
];

List<_TutorSlot> _tutorSchedule(int assignment) {
  const odd = [1, 5, 9, 3, 7, 11];
  final otherOrder = [for (final task in odd) task + 1];
  final first = assignment.isOdd ? odd : otherOrder;
  final second = assignment.isOdd ? otherOrder : odd;
  final firstBuild = assignment <= 2 ? _Build.baseline : _Build.candidate;
  final secondBuild = firstBuild == _Build.baseline
      ? _Build.candidate
      : _Build.baseline;
  return [
    for (final (index, task) in first.indexed)
      (task: task, round: 1, order: index + 1, build: firstBuild),
    for (final (index, task) in second.reversed.indexed)
      (task: task, round: 2, order: index + 1, build: secondBuild),
  ];
}

List<_ReadingSlot> _readingSchedule(int assignment) {
  final xFirst = assignment <= 2;
  final readsFirst = assignment.isOdd;
  return [
    (
      group: xFirst ? 'X' : 'Y',
      order: 1,
      condition: readsFirst ? _Condition.reading : _Condition.review,
    ),
    (
      group: xFirst ? 'Y' : 'X',
      order: 2,
      condition: readsFirst ? _Condition.review : _Condition.reading,
    ),
  ];
}

_TutorType _taskType(int task) => switch (task) {
  <= 4 => _TutorType.transfer,
  <= 8 => _TutorType.correction,
  _ => _TutorType.replay,
};

_Json _participantTemplate(int ordinal) {
  final assignment = (ordinal - 1) % 4 + 1;
  return {
    'id': 'p${ordinal.toString().padLeft(2, '0')}',
    'assignment': assignment,
    'environment': {for (final field in _environmentFields) field: null},
    'tutoring': [
      for (final slot in _tutorSchedule(assignment))
        {
          ..._tutorSlotJson(slot),
          'status': null,
          'precheck': null,
          'replacement': null,
          'unpromptedAccess': null,
          'independentPass': null,
          'hostHint': null,
          'assistedPass': null,
          'firstAccessSeconds': null,
          'completionSeconds': null,
          'extraActions': null,
          if (_taskType(slot.task) == _TutorType.replay) 'replay': null,
          'reason': null,
          'observation': null,
        },
    ],
    'reading': [
      for (final slot in _readingSchedule(assignment))
        {
          ..._readingSlotJson(slot),
          'status': null,
          'totalSeconds': null,
          'studySeconds': null,
          'immediateWords': _emptyWordScores(slot.group),
          'completeRelation': null,
          'followUp': {
            'status': null,
            'hours': null,
            'words': _emptyWordScores(slot.group),
            'reason': null,
          },
          'reason': null,
        },
    ],
  };
}

_Json _tutorSlotJson(_TutorSlot slot) => {
  'task': slot.task,
  'round': slot.round,
  'order': slot.order,
  'build': slot.build.name,
};

_Json _readingSlotJson(_ReadingSlot slot) => {
  'group': slot.group,
  'order': slot.order,
  'condition': slot.condition.name,
};

List<_Participant> _readParticipants(Object? data) {
  final root = _object(data, 'Record file');
  if (root['format'] != _recordsFormat) {
    throw const FormatException('Unsupported learner pilot record format.');
  }
  final participants = <_Participant>[];
  final seen = <String>{};
  for (final item in _list(root['participants'], 'participants')) {
    final value = _object(item, 'Participant');
    final id = _text(value['id'], 'Participant id');
    if (!seen.add(id.toLowerCase())) {
      throw FormatException('Participant id occurs twice: $id.');
    }
    final assignment = _integer(
      value['assignment'],
      '$id.assignment',
      min: 1,
      max: 4,
    );
    final environment = value['environment'] == null
        ? const <String, Object?>{}
        : _object(value['environment'], '$id.environment');
    final tutorSlots = _tutorSchedule(assignment);
    final readSlots = _readingSchedule(assignment);
    final tutorRows = _indexedRows(
      value['tutoring'],
      'task',
      tutorSlots.map((s) => s.task).toSet(),
      '$id.tutoring',
    );
    final readingRows = _indexedRows(
      value['reading'],
      'group',
      readSlots.map((s) => s.group).toSet(),
      '$id.reading',
    );
    participants.add((
      id: id,
      assignment: assignment,
      environment: {
        for (final field in _environmentFields)
          field: _optionalText(environment[field], '$id.environment.$field'),
      },
      tutoring: [
        for (final slot in tutorSlots)
          _readTutor(tutorRows[slot.task]!, slot, id),
      ],
      reading: [
        for (final slot in readSlots)
          _readReading(readingRows[slot.group]!, slot, id),
      ],
    ));
  }
  return participants;
}

Map<Object, _Json> _indexedRows(
  Object? value,
  String key,
  Set<Object> expected,
  String label,
) {
  final rows = <Object, _Json>{};
  for (final item in _list(value, label)) {
    final row = _object(item, label);
    final id = row[key];
    if (id == null || !expected.contains(id) || rows.containsKey(id)) {
      throw FormatException('$label has an unknown or repeated $key.');
    }
    rows[id] = row;
  }
  if (rows.length != expected.length) {
    throw FormatException(
      '$label must retain every assigned row, including blank rows.',
    );
  }
  return rows;
}

_TutorRecord _readTutor(_Json row, _TutorSlot slot, String id) {
  final label = '$id task ${slot.task}';
  _checkSchedule(row, _tutorSlotJson(slot), label);
  final status = _enum(row['status'], _Status.values, '$label.status');
  final precheck = _enum(
    row['precheck'],
    _Familiarity.values,
    '$label.precheck',
  );
  final replacement = _readReplacement(row['replacement'], label);
  final unprompted = _bit(row['unpromptedAccess'], '$label.unpromptedAccess');
  final independent = _bit(row['independentPass'], '$label.independentPass');
  final hint = _bit(row['hostHint'], '$label.hostHint');
  final assisted = _bit(row['assistedPass'], '$label.assistedPass');
  final first = _number(
    row['firstAccessSeconds'],
    '$label.firstAccessSeconds',
    max: 120,
  );
  final end = _number(
    row['completionSeconds'],
    '$label.completionSeconds',
    max: 120,
  );
  final extra = row['extraActions'] == null
      ? null
      : _integer(row['extraActions'], '$label.extraActions');
  final replay = _readReplay(row['replay'], slot, label);
  final reason = _optionalText(row['reason'], '$label.reason');
  _checkMeasurements(status, reason, [
    unprompted,
    independent,
    hint,
    assisted,
    first,
    end,
    extra,
    replay,
  ], label);
  if (first != null && end != null && first > end) {
    throw FormatException('$label first access must precede the measured end.');
  }
  if (assisted != null && hint != 1) {
    throw FormatException(
      '$label assisted outcome requires a recorded host hint.',
    );
  }
  if (status == _Status.timedOut && independent == 1) {
    throw FormatException(
      '$label cannot have an independent pass after timeout.',
    );
  }
  return (
    slot: slot,
    status: status,
    precheck: precheck,
    replacement: replacement,
    unpromptedAccess: unprompted,
    independentPass: independent,
    hostHint: hint,
    assistedPass: assisted,
    firstAccessSeconds: first,
    completionSeconds: end,
    extraActions: extra,
    replay: replay,
    reason: reason,
  );
}

_Replacement? _readReplacement(Object? replacement, String label) {
  if (replacement == null) return null;
  final value = _object(replacement, '$label.replacement');
  return (
    stimulus: _text(value['stimulus'], '$label.replacement.stimulus'),
    precheck: _enum(
      value['precheck'],
      _Familiarity.values,
      '$label.replacement.precheck',
    ),
  );
}

List<_Json>? _readReplay(Object? value, _TutorSlot slot, String label) {
  if (value == null) return null;
  if (_taskType(slot.task) != _TutorType.replay) {
    throw FormatException('$label does not have a replay selection.');
  }
  return _list(value, '$label.replay').map((item) {
    final entry = _object(item, '$label.replay entry');
    return {
      for (final part in ['word', 'book', 'meaning'])
        part: _text(entry[part], '$label.replay.$part'),
    };
  }).toList();
}

_ReadingRecord _readReading(_Json row, _ReadingSlot slot, String id) {
  final label = '$id reading group ${slot.group}';
  _checkSchedule(row, _readingSlotJson(slot), label);
  final status = _enum(row['status'], _Status.values, '$label.status');
  final total = _number(row['totalSeconds'], '$label.totalSeconds', max: 180);
  final study = _number(row['studySeconds'], '$label.studySeconds', max: 180);
  final immediate = _readWords(
    row['immediateWords'],
    slot.group,
    '$label.immediateWords',
  );
  final relation = _bit(row['completeRelation'], '$label.completeRelation');
  final followUp = _readFollowUp(row['followUp'], slot.group, label);
  final reason = _optionalText(row['reason'], '$label.reason');
  _checkMeasurements(status, reason, [
    total,
    study,
    ...immediate.values,
    relation,
    followUp.status,
  ], label);
  if (total != null && study != null && study > total) {
    throw FormatException('$label study time cannot exceed the total time.');
  }
  return (
    slot: slot,
    status: status,
    totalSeconds: total,
    studySeconds: study,
    immediateWords: immediate,
    completeRelation: relation,
    followUp: followUp,
    reason: reason,
  );
}

_FollowUp _readFollowUp(Object? value, String group, String label) {
  final row = value == null
      ? const <String, Object?>{}
      : _object(value, '$label.followUp');
  final status = _enum(
    row['status'],
    _FollowUpState.values,
    '$label.followUp.status',
  );
  final hours = _number(row['hours'], '$label.followUp.hours');
  final words = _readWords(row['words'], group, '$label.followUp.words');
  final reason = _optionalText(row['reason'], '$label.followUp.reason');
  if (status == _FollowUpState.attended) {
    if (hours == null || hours == 0) {
      throw FormatException(
        '$label attended follow-up requires the actual elapsed hours.',
      );
    }
  } else if (hours != null || words.values.any((score) => score != null)) {
    throw FormatException(
      '$label follow-up scores and interval require attendance.',
    );
  }
  if (status == _FollowUpState.missed && reason == null) {
    throw FormatException('$label missed follow-up requires a reason.');
  }
  return (status: status, hours: hours, words: words, reason: reason);
}

Map<String, int?> _emptyWordScores(String group) => {
  for (final word in _wordGroups[group]!) word: null,
};

Map<String, int?> _readWords(Object? value, String group, String label) {
  if (value == null) return _emptyWordScores(group);
  final row = _object(value, label);
  final expected = _wordGroups[group]!;
  if (row.length != expected.length || !expected.every(row.containsKey)) {
    throw FormatException(
      '$label must contain exactly the words assigned to group $group.',
    );
  }
  return {for (final word in expected) word: _bit(row[word], '$label.$word')};
}

void _checkSchedule(_Json row, _Json expected, String label) {
  for (final field in expected.entries) {
    final value = row[field.key];
    if (value != field.value || (field.value is int && value is! int)) {
      throw FormatException(
        '$label has ${field.key} inconsistent with its assignment.',
      );
    }
  }
}

void _checkMeasurements(
  _Status? status,
  String? reason,
  List<Object?> measurements,
  String label,
) {
  if (status?.started != true && measurements.any((value) => value != null)) {
    throw FormatException('$label has measurements without a recorded start.');
  }
  if ((status == _Status.notStarted || status == _Status.interrupted) &&
      reason == null) {
    throw FormatException(
      '$label requires a reason for a missed start or interruption.',
    );
  }
}

_Json _object(Object? value, String label) {
  if (value is _Json) return value;
  throw FormatException('$label must be a JSON object.');
}

List<Object?> _list(Object? value, String label) {
  if (value is List<Object?>) return value;
  throw FormatException('$label must be a JSON array.');
}

String? _optionalText(Object? value, String label) {
  if (value == null) return null;
  if (value is String) return value.trim().isEmpty ? null : value.trim();
  throw FormatException('$label must be text or null.');
}

String _text(Object? value, String label) {
  final text = _optionalText(value, label);
  if (text != null) return text;
  throw FormatException('$label is required.');
}

int _integer(Object? value, String label, {int min = 0, int? max}) {
  if (value is int && value >= min && (max == null || value <= max)) {
    return value;
  }
  throw FormatException('$label must be an integer in the allowed range.');
}

int? _bit(Object? value, String label) =>
    value == null ? null : _integer(value, label, max: 1);

num? _number(Object? value, String label, {num? max}) {
  if (value == null) return null;
  if (value is num &&
      value.isFinite &&
      value >= 0 &&
      (max == null || value <= max)) {
    return value;
  }
  throw FormatException(
    '$label must be a finite number in the allowed range or null.',
  );
}

T? _enum<T extends Enum>(Object? value, List<T> values, String label) {
  if (value == null) return null;
  final match = values.where((item) => item.name == value).firstOrNull;
  if (match != null) return match;
  throw FormatException(
    '$label must be one of ${values.map((e) => e.name).join(', ')} or null.',
  );
}

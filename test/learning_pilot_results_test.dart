import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../scripts/learning_pilot_results.dart';

typedef _Json = Map<String, Object?>;

_Json _map(Object? value) => (value as Map).cast<String, Object?>();

List<_Json> _rows(Object? value) =>
    (value as List).map(_map).toList(growable: false);

_Json _template(List<int> ids) =>
    _map(jsonDecode(jsonEncode(buildLearningPilotTemplate(ids))));

_Json _tutor(_Json person, int task) =>
    _rows(person['tutoring']).singleWhere((row) => row['task'] == task);

_Json _reading(_Json person, String group) =>
    _rows(person['reading']).singleWhere((row) => row['group'] == group);

void _completeTutor(_Json row, int passed, String precheck, int seconds) {
  row
    ..['status'] = 'completed'
    ..['unpromptedAccess'] = passed
    ..['independentPass'] = passed
    ..['firstAccessSeconds'] = 12
    ..['completionSeconds'] = seconds
    ..['precheck'] = precheck
    ..['hostHint'] = 0;
}

void _beginReading(
  _Json row,
  List<int?> scores,
  int total,
  int study, {
  String status = 'completed',
}) {
  row
    ..['status'] = status
    ..['totalSeconds'] = total
    ..['studySeconds'] = study
    ..['completeRelation'] = scores.every((value) => value == 1) ? 1 : 0;
  final words = _map(row['immediateWords']);
  for (final (index, word) in words.keys.indexed) {
    words[word] = scores[index];
  }
}

void _followUp(_Json row, List<int?> scores, num hours, {String? reason}) {
  final delayed = _map(row['followUp']);
  delayed
    ..['status'] = 'attended'
    ..['hours'] = hours
    ..['reason'] = reason;
  final words = _map(delayed['words']);
  for (final (index, word) in words.keys.indexed) {
    words[word] = scores[index];
  }
}

void main() {
  test(
    'writes the four assignments with counterbalanced task and group order',
    () {
      final people = _rows(_template([1, 2, 3, 4, 5])['participants']);
      expect(people.map((row) => row['id']), [
        'p01',
        'p02',
        'p03',
        'p04',
        'p05',
      ]);
      expect(people.map((row) => row['assignment']), [1, 2, 3, 4, 1]);
      const oddFirst = [1, 5, 9, 3, 7, 11, 12, 8, 4, 10, 6, 2];
      const evenFirst = [2, 6, 10, 4, 8, 12, 11, 7, 3, 9, 5, 1];
      const study = [
        ['X-reading', 'Y-review'],
        ['X-review', 'Y-reading'],
        ['Y-reading', 'X-review'],
        ['Y-review', 'X-reading'],
      ];
      for (var index = 0; index < 4; index++) {
        final rows = _rows(people[index]['tutoring']);
        expect(
          rows.map((row) => row['task']),
          index.isEven ? oddFirst : evenFirst,
        );
        expect(rows.map((row) => row['round']), [
          1,
          1,
          1,
          1,
          1,
          1,
          2,
          2,
          2,
          2,
          2,
          2,
        ]);
        expect(rows.map((row) => row['order']), [
          1,
          2,
          3,
          4,
          5,
          6,
          1,
          2,
          3,
          4,
          5,
          6,
        ]);
        expect(rows.take(6).map((row) => row['build']).toSet(), {
          index < 2 ? 'baseline' : 'candidate',
        });
        expect(
          _rows(
            people[index]['reading'],
          ).map((row) => '${row['group']}-${row['condition']}'),
          study[index],
        );
      }
    },
  );

  test(
    'blank or unscored tasks retain eligibility states and do not invent samples',
    () {
      final empty = summarizeLearningPilotRecords(_template([1, 2, 3, 4]));
      expect(empty['participantsRegistered'], 4);
      expect(empty['participantsWithTutoringStarted'], 0);
      expect(empty['participantsWithReadingStarted'], 0);
      final transfer = _map(
        _map(
          _map(_map(empty['tutoring'])['byBuildAndType'])['baseline'],
        )['transfer'],
      );
      expect(transfer['assigned'], 8);
      expect(transfer['unrecorded'], 8);
      expect(transfer['notStarted'], 0);
      expect(transfer['independentPass'], {
        'passed': 0,
        'denominator': 0,
        'unscored': 0,
      });
      final score = _map(
        _map(_map(empty['reading'])['paired'])['delayedScore'],
      );
      expect(score['n'], 0);
      expect(score['difference'], {'n': 0, 'sum': null, 'mean': null});
    },
  );

  test('counts timeout, interruption and hints against started tasks only', () {
    final data = _template([1, 2]);
    final [one, two] = _rows(data['participants']);
    _tutor(one, 1)
      ..['status'] = 'timedOut'
      ..['unpromptedAccess'] = 1
      ..['independentPass'] = 0
      ..['hostHint'] = 1
      ..['assistedPass'] = 1
      ..['firstAccessSeconds'] = 19
      ..['completionSeconds'] = 120;
    _tutor(one, 3)
      ..['status'] = 'interrupted'
      ..['reason'] = 'equipment';
    _completeTutor(_tutor(two, 2), 0, 'unfamiliar', 50);
    _tutor(two, 4)
      ..['status'] = 'notStarted'
      ..['reason'] = 'withdrawn';

    final summary = summarizeLearningPilotRecords(data);
    final tutoring = _map(summary['tutoring']);
    final transfer = _map(
      _map(_map(tutoring['byBuildAndType'])['baseline'])['transfer'],
    );
    expect(
      [
        'assigned',
        'started',
        'notStarted',
        'completed',
        'timedOut',
        'interrupted',
      ].map((key) => transfer[key]),
      [4, 3, 1, 1, 1, 1],
    );
    expect(transfer['unpromptedAccess'], {
      'passed': 1,
      'denominator': 3,
      'unscored': 1,
    });
    expect(transfer['independentPass'], {
      'passed': 0,
      'denominator': 3,
      'unscored': 1,
    });
    expect(transfer['assistedPass'], {
      'passed': 1,
      'denominator': 1,
      'unscored': 0,
    });
    expect(transfer['firstAccessSeconds'], {'n': 2, 'sum': 31, 'mean': 15.5});
    expect(transfer['completionSeconds'], {'n': 1, 'sum': 50, 'mean': 50});
    expect(
      _rows(
        tutoring['nonCompletion'],
      ).map((row) => (row['status'], row['reason'])),
      [
        ('timedOut', null),
        ('interrupted', 'equipment'),
        ('notStarted', 'withdrawn'),
      ],
    );
  });

  test(
    'pairs by participant and task even when builds swap and prechecks differ',
    () {
      final data = _template([1, 2, 3, 4]);
      final [one, two, three, four] = _rows(data['participants']);
      _completeTutor(_tutor(one, 1), 0, 'unfamiliar', 55);
      _completeTutor(_tutor(one, 2), 1, 'unfamiliar', 52);
      _completeTutor(_tutor(two, 1), 0, 'familiar', 71);
      _completeTutor(_tutor(two, 2), 1, 'unfamiliar', 65);
      _completeTutor(_tutor(three, 1), 1, 'familiar', 40);
      _tutor(three, 1)['replacement'] = {
        'stimulus': 'alternate-bank',
        'precheck': 'unfamiliar',
      };
      _completeTutor(_tutor(three, 2), 1, 'unfamiliar', 42);
      _completeTutor(_tutor(four, 1), 0, 'unsure', 75);
      _completeTutor(_tutor(four, 2), 1, 'familiar', 65);

      final tutoring = _map(summarizeLearningPilotRecords(data)['tutoring']);
      final pairs = _rows(tutoring['byTaskPair']);
      expect(pairs.map((row) => row['tasks']), [
        [1, 2],
        [3, 4],
        [5, 6],
        [7, 8],
        [9, 10],
        [11, 12],
      ]);
      final strata = _map(pairs.first['byPrecheck']);
      final balanced = _map(_map(strata['balanced'])['independentPass']);
      expect(balanced['n'], 2);
      expect(_map(balanced['reference'])['sum'], 1);
      expect(_map(balanced['treatment'])['sum'], 2);
      expect(balanced['treatmentHigher'], 1);
      expect(balanced['equal'], 1);
      final imbalanced = _map(_map(strata['imbalanced'])['independentPass']);
      expect(imbalanced['n'], 1);
      expect(imbalanced['treatmentLower'], 1);
      expect(_map(strata['unverified'])['bothCompleted'], 1);
      final raw = _rows(tutoring['rawPairs']);
      final second = raw.singleWhere(
        (row) => row['participant'] == 'p02' && row['pair'] == 1,
      );
      expect(_map(second['baseline'])['task'], 2);
      expect(_map(second['candidate'])['task'], 1);
      final replaced = raw.singleWhere(
        (row) => row['participant'] == 'p03' && row['pair'] == 1,
      );
      final candidate = _map(replaced['candidate']);
      expect(candidate['precheck'], 'familiar');
      expect(candidate['replacement'], {
        'stimulus': 'alternate-bank',
        'precheck': 'unfamiliar',
      });
    },
  );

  test(
    'retains same-spelling replay members with different book and meaning',
    () {
      final data = _template([1]);
      final person = _rows(data['participants']).single;
      final remembered = [
        {'word': 'seal', 'book': '动物词书', 'meaning': '海豹'},
        {'word': 'seal', 'book': '物品词书', 'meaning': '封条'},
      ];
      _tutor(person, 11)
        ..['status'] = 'completed'
        ..['independentPass'] = 0
        ..['replay'] = remembered;
      final summary = _map(summarizeLearningPilotRecords(data)['tutoring']);
      final pair = _rows(
        summary['rawPairs'],
      ).singleWhere((row) => row['pair'] == 6);
      expect(_map(pair['baseline'])['replay'], remembered);
      expect(_map(pair['baseline'])['independentPass'], 0);
    },
  );

  test(
    'reports crossed groups and uses separate matched samples for each measure',
    () {
      final data = _template([1, 2, 3]);
      final [one, two, three] = _rows(data['participants']);
      _beginReading(_reading(one, 'X'), [1, 1, 1], 120, 80);
      _beginReading(_reading(one, 'Y'), [1, 0, 0], 80, 55);
      _followUp(_reading(one, 'X'), [1, 1, 1], 24);
      _followUp(_reading(one, 'Y'), [1, 0, 1], 25);
      _beginReading(_reading(two, 'X'), [1, 1, 0], 60, 45);
      _beginReading(_reading(two, 'Y'), [1, 0, 1], 110, 85);
      _map(_reading(two, 'X')['followUp'])
        ..['status'] = 'missed'
        ..['reason'] = 'unable to attend';
      _followUp(
        _reading(two, 'Y'),
        [1, null, 0],
        23.5,
        reason: 'one item skipped',
      );
      _beginReading(
        _reading(three, 'Y'),
        [0, 0, 0],
        180,
        160,
        status: 'timedOut',
      );
      _beginReading(_reading(three, 'X'), [1, 1, 1], 75, 59);

      final output = summarizeLearningPilotRecords(data);
      expect(output['participantsWithReadingStarted'], 3);
      final reading = _map(output['reading']);
      final pairs = _map(reading['paired']);
      expect(pairs['assignedPairs'], 3);
      expect(pairs['bothCompleted'], 2);
      final immediate = _map(pairs['immediateScore']);
      expect(immediate['difference'], {'n': 2, 'sum': 2, 'mean': 1});
      expect(immediate['treatmentHigher'], 1);
      expect(immediate['equal'], 1);
      expect(_map(pairs['delayedScore'])['difference'], {
        'n': 1,
        'sum': 1,
        'mean': 1,
      });
      expect(_map(pairs['totalSeconds'])['difference'], {
        'n': 2,
        'sum': 90,
        'mean': 45,
      });
      expect(_map(pairs['studySeconds'])['difference'], {
        'n': 2,
        'sum': 65,
        'mean': 32.5,
      });
      expect(
        _map(_map(reading['pairedByAssignment'])['3'])['bothCompleted'],
        0,
      );
      final conditions = _map(reading['byCondition']);
      final read = _map(conditions['reading']);
      expect(read['started'], 3);
      expect(read['timedOut'], 1);
      expect(read['immediateScore'], {'n': 3, 'sum': 5, 'mean': 5 / 3});
      expect(read['totalSeconds'], {'n': 2, 'sum': 230, 'mean': 115});
      expect(_map(read['followUp'])['incompleteWordScores'], 1);
      expect(_map(_map(conditions['review'])['followUp'])['missed'], 1);
      final raw = _rows(reading['rawPairs'])[1];
      expect(
        (_map(raw['reading'])['group'], _map(raw['reading'])['order']),
        ('Y', 2),
      );
      expect(
        (_map(raw['review'])['group'], _map(raw['review'])['order']),
        ('X', 1),
      );
      final missing = _rows(reading['followUpMissing']);
      expect(missing.map((row) => row['status']), ['missed', 'attended']);
      expect(missing.last['wordsWithoutScore'], ['receipt']);
      final strata = _rows(reading['byGroupConditionAndOrder']);
      expect(strata, hasLength(8));
      final firstX = strata.singleWhere(
        (row) =>
            row['group'] == 'X' &&
            row['condition'] == 'reading' &&
            row['order'] == 1,
      );
      expect(firstX['started'], 1);
    },
  );

  test(
    'rejects repeated participants, repeated rows and mixed condition assignments',
    () {
      final duplicate = _template([1, 2]);
      _rows(duplicate['participants']).last['id'] = 'P01';
      expect(
        () => summarizeLearningPilotRecords(duplicate),
        throwsFormatException,
      );

      final rows = _template([1]);
      final person = _rows(rows['participants']).single;
      (person['tutoring'] as List).add(_tutor(person, 1));
      expect(() => summarizeLearningPilotRecords(rows), throwsFormatException);

      final assignment = _template([1]);
      final other = _rows(assignment['participants']).single;
      _reading(other, 'X')['condition'] = 'review';
      expect(
        () => summarizeLearningPilotRecords(assignment),
        throwsFormatException,
      );
      expect(() => buildLearningPilotTemplate([1, 1]), throwsFormatException);
    },
  );

  test('rejects contradictory measurements and missing follow-up reasons', () {
    void invalid(void Function(_Json) change) {
      final data = _template([1]);
      change(_rows(data['participants']).single);
      expect(() => summarizeLearningPilotRecords(data), throwsFormatException);
    }

    invalid((person) => _tutor(person, 1)['independentPass'] = 1);
    invalid((person) {
      _tutor(person, 1)
        ..['status'] = 'timedOut'
        ..['independentPass'] = 1;
    });
    invalid((person) {
      _tutor(person, 1)
        ..['status'] = 'completed'
        ..['firstAccessSeconds'] = 100
        ..['completionSeconds'] = 35;
    });
    invalid(
      (person) => _beginReading(_reading(person, 'X'), [0, 0, 1], 70, 80),
    );
    invalid((person) {
      final row = _reading(person, 'Y');
      _beginReading(row, [1, 0, 1], 82, 64);
      _map(row['followUp'])['status'] = 'missed';
    });
    invalid((person) {
      final row = _reading(person, 'X');
      _beginReading(row, [1, 1, 1], 65, 50);
      _followUp(row, [1, 0, 1], 0);
    });
  });

  test(
    'CLI verifies the exact source bytes and rejects invalid records without output',
    () async {
      Future<ProcessResult> run(List<String> values) => Process.run('dart', [
        'run',
        'scripts/learning_pilot_results.dart',
        ...values,
      ], runInShell: Platform.isWindows);
      final directory = Directory.systemTemp.createTempSync(
        'pilot-summary-test-',
      );
      final path = File.fromUri(directory.uri.resolve('working.json'));
      addTearDown(() {
        if (path.existsSync()) path.deleteSync();
        directory.deleteSync();
      });
      final prepared = await run(['--prepare', '1']);
      expect(prepared.exitCode, 0, reason: '${prepared.stderr}');
      path.writeAsStringSync(prepared.stdout as String);
      final bytes = path.readAsBytesSync();
      final summary = await run(['--summarize', path.path]);
      expect(summary.exitCode, 0, reason: '${summary.stderr}');
      expect(
        _map(jsonDecode(summary.stdout as String))['sourceSha256'],
        sha256.convert(bytes).toString(),
      );
      expect(path.readAsBytesSync(), bytes);
      path.writeAsStringSync('{"format": "unexpected"}');
      final invalid = await run(['--summarize', path.path]);
      expect(invalid.exitCode, 65);
      expect((invalid.stdout as String).trim(), isEmpty);
      expect(
        invalid.stderr,
        contains('Unsupported learner pilot record format'),
      );
    },
  );
}

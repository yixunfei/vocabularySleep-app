import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

part 'learning_pilot_result_records.dart';
part 'learning_pilot_result_summary.dart';

const _recordsFormat = 'learning.pilot-records.v1';
const _summaryFormat = 'learning.pilot-summary.v1';
const _prettyJson = JsonEncoder.withIndent('  ');

void main(List<String> args) {
  try {
    if (args case ['--prepare', ...final ordinals] when ordinals.isNotEmpty) {
      stdout.writeln(
        _prettyJson.convert(
          buildLearningPilotTemplate(
            ordinals.map((item) {
              final ordinal = int.tryParse(item);
              if (ordinal == null || ordinal <= 0) {
                throw const FormatException(
                  'Use positive participant numbers.',
                );
              }
              return ordinal;
            }),
          ),
        ),
      );
      return;
    }
    if (args case ['--summarize', final path]) {
      final bytes = File(path).readAsBytesSync();
      final summary = summarizeLearningPilotRecords(
        jsonDecode(utf8.decode(bytes)),
      );
      stdout.writeln(
        _prettyJson.convert({
          ...summary,
          'sourceSha256': sha256.convert(bytes).toString(),
        }),
      );
      return;
    }
    stderr.writeln('''
Usage:
  dart run scripts/learning_pilot_results.dart --prepare 1 2 3 4
  dart run scripts/learning_pilot_results.dart --summarize records.json''');
    exitCode = 64;
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exitCode = 65;
  } on FileSystemException catch (error) {
    stderr.writeln(error);
    exitCode = 74;
  }
}

Map<String, Object?> buildLearningPilotTemplate(Iterable<int> ordinals) {
  final seen = <int>{};
  final participants = <_Json>[];
  for (final ordinal in ordinals) {
    if (ordinal <= 0 || !seen.add(ordinal)) {
      throw const FormatException(
        'Participant numbers must be positive and unique.',
      );
    }
    participants.add(_participantTemplate(ordinal));
  }
  return {'format': _recordsFormat, 'participants': participants};
}

Map<String, Object?> summarizeLearningPilotRecords(Object? records) =>
    _summarize(_readParticipants(records));

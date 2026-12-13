import 'dart:io';

import 'learning_pilot_bootstrap.dart';
import 'reading_crossover_pilot_fixture.dart';

void main() {
  final sandbox = openOfflineLearningPilot();
  final selection = Platform.environment['READING_CROSSOVER_CASE'];
  final task = ReadingCrossoverCase.values
      .where((candidate) => candidate.code == selection)
      .firstOrNull;
  if (task == null) {
    throw ArgumentError(
      'READING_CROSSOVER_CASE must be X-reading, X-review, Y-reading, or Y-review.',
    );
  }
  runLearningPilot(
    sandbox,
    caseId: task.code,
    prepare: (app) => prepareReadingCrossoverCase(app, task),
  );
}

import 'dart:io';

import 'package:vocabulary_sleep_app/main.dart' as application;

import 'learning_pilot_bootstrap.dart';
import 'learning_pilot_cases.dart';
import 'learning_pilot_preparation.dart';

void main() {
  final sandbox = openOfflineLearningPilot();
  final selection = Platform.environment['LEARNING_PILOT_CASE'];
  if (selection == null) {
    application.main();
    return;
  }
  final number = int.tryParse(selection);
  if (number == null || !learningPilotCases.containsKey(number)) {
    throw ArgumentError('LEARNING_PILOT_CASE must be a task from 1 to 12.');
  }
  runLearningPilot(
    sandbox,
    caseId: number,
    prepare: (app) => prepareLearningPilotCase(app, number),
  );
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/repositories/practice_writer_ownership.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_runtime_selection_v2.dart';

import 'support/lexicon_forward_process.dart';
import 'support/lexicon_rehearsal_application.dart';
import 'support/lexicon_rollback_process_fixture.dart';
import 'support/lexicon_rollback_process_delta.dart';
import 'support/lexicon_rollback_process_probe.dart';
import 'support/practice_process_sandbox.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('complete application opens and resumes a rollback fixture', (
    tester,
  ) async {
    final phase = practiceProcessSetting('PRACTICE_PROCESS_TEST_PHASE');
    final workflow = practiceProcessSetting('PRACTICE_PROCESS_TEST_WORKFLOW');
    final interrupted = workflow == 'lexicon-round-trip-interrupted';
    if (interrupted && !Platform.isAndroid) {
      throw StateError('Interruption requires the Android rehearsal runner');
    }
    final roundTrip = workflow == 'lexicon-round-trip' || interrupted;
    final phases = [
      if (roundTrip) 'legacy',
      if (interrupted) 'forward-interrupt',
      if (roundTrip) 'forward',
      'prepare',
      'resume',
      'verify',
    ];
    if (phase == null || !phases.contains(phase)) {
      throw StateError('Unexpected native lexicon rehearsal phase');
    }
    final sandbox = PracticeProcessSandbox.open();
    final root = sandbox.root.path;
    for (final name in ['support', 'documents', 'cache', 'temp', 'downloads']) {
      final directory = Directory(p.join(root, name));
      await directory.create();
      await checkedRollbackPath(root, directory.path, directory: true);
    }
    final evidence = rollbackEvidenceFile(root, phase);
    if (await FileSystemEntity.type(evidence.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError('This phase already has evidence');
    }
    final fixtureFile = rollbackEvidenceFile(root, 'fixture');
    final oldPaths = PathProviderPlatform.instance;
    final oldSecrets = FlutterSecureStoragePlatform.instance;
    final oldHttp = HttpOverrides.current;
    PathProviderPlatform.instance = sandbox;
    FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
    HttpOverrides.global = OfflineProcessHttpOverrides();
    PracticeWriterOwnership? runtimeOwner;
    try {
      if (phase == 'legacy') {
        await runLegacyRehearsal(
          tester,
          root,
          historicalVersion: int.tryParse(
            practiceProcessSetting('PRACTICE_PROCESS_TEST_HISTORICAL_SCHEMA') ??
                '',
          ),
        );
        return;
      }
      if (phase == 'forward' || phase == 'forward-interrupt') {
        final step = phase == 'forward-interrupt'
            ? ForwardRehearsalStep.interrupt
            : interrupted
            ? ForwardRehearsalStep.recover
            : ForwardRehearsalStep.continuous;
        await runForwardRehearsal(tester, root, step: step);
        return;
      }
      final newFixture = phase == 'prepare' && !roundTrip;
      final fixture = newFixture
          ? await prepareRollbackProcessFixture(root)
          : await readRollbackEvidence(fixtureFile);
      if (newFixture) {
        await fixtureFile.create(exclusive: true);
        await fixtureFile.writeAsString(jsonEncode(fixture), flush: true);
      }
      await assertRollbackFixtureFiles(root, fixture);
      final candidate = await checkedRollbackPath(
        root,
        fixture['candidate'],
        directory: true,
      );
      final selection = await _selectRollbackRuntime(root, phase, fixture);
      runtimeOwner = await selection.acquireRehearsalRuntime();
      final location = await selection.openLocation();
      expect(location.generation, roundTrip ? 3 : 2);
      expect(location.isRollbackRehearsal, isTrue);
      expect(location.databasePath, p.join(candidate, 'application.sqlite'));
      final databasePath = location.databasePath;
      final previousPhases = switch (phase) {
        'resume' => ['prepare'],
        'verify' => ['prepare', 'resume'],
        _ => <String>[],
      };
      final previous = <Map<String, Object?>>[];
      for (final prior in previousPhases) {
        final report = await readRollbackEvidence(
          rollbackEvidenceFile(root, prior),
        );
        expect(report['candidate'], candidate);
        expect(report['runtimeGeneration'], location.generation);
        expect(report['selectedDatabasePath'], databasePath);
        expect(report['pid'], isNot(pid));
        await checkRollbackProcessCheckpoint(root, report['checkpoint']);
        previous.add(report);
      }
      await runLexiconRehearsalApplication(
        tester,
        location,
        (state, database) =>
            driveRollbackProcess(phase, state, database, fixture),
      );
      await assertRollbackFixtureFiles(root, fixture);
      final report = inspectClosedRollbackDatabase(
        databasePath,
        phase,
        fixture,
      );
      report['runtimeGeneration'] = location.generation;
      report['selectedDatabasePath'] = databasePath;
      final receipts = report['receiptSha256'] as Map;
      for (final prior in previous) {
        for (final receipt in (prior['receiptSha256'] as Map).entries) {
          expect(
            receipts[receipt.key],
            receipt.value,
            reason: 'Committed receipt changed',
          );
        }
      }
      if (phase != 'verify') {
        report['checkpoint'] = await checkpointRollbackProcess(
          root,
          databasePath,
          phase,
        );
      }
      if (phase == 'resume') {
        report['delta'] = await replayRollbackProcessDelta(
          root,
          fixture,
          previous.single,
          report,
        );
      }
      await evidence.create(exclusive: true);
      await evidence.writeAsString(jsonEncode(report), flush: true);
    } finally {
      runtimeOwner?.close();
      PathProviderPlatform.instance = oldPaths;
      FlutterSecureStoragePlatform.instance = oldSecrets;
      HttpOverrides.global = oldHttp;
    }
  });
}

Future<LexiconRuntimeSelectionV2> _selectRollbackRuntime(
  String root,
  String phase,
  Map<String, Object?> fixture,
) async {
  final generation = (fixture['canonicalGeneration'] as int?) ?? 1;
  if (phase != 'prepare' || generation == 2) {
    await checkedRollbackPath(root, p.join(root, 'lexicon-runtime.sqlite'));
  }
  final canonical = await checkedRollbackPath(root, fixture['canonical']);
  final selection = await LexiconRuntimeSelectionV2.open(
    root,
    initialDatabasePath: canonical,
    initialContentRoot: p.join(p.dirname(canonical), 'content'),
  );
  if (phase == 'prepare') {
    final source = await selection.openLocation();
    expect(source.generation, generation);
    expect(source.databasePath, canonical);
    expect(source.isRollbackRehearsal, isFalse);
    final preview = await selection.prepareRollbackRehearsal(
      fixture['candidate'] as String,
    );
    expect(selection.current.generation, generation);
    final request = const Uuid().v4();
    expect(preview.sourceSha256, fixture['canonicalSha256']);
    expect(
      await selection.confirmRollbackRehearsal(preview, request),
      generation + 1,
    );
    expect(
      await selection.confirmRollbackRehearsal(preview, request),
      generation + 1,
    );
  }
  return selection;
}

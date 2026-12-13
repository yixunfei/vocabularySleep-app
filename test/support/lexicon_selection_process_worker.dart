import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_restore_preview_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_rollback_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/services/app_log_service.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_runtime_selection_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';

import '../../integration_test/support/lexicon_rollback_process_fixture.dart';
import '../../integration_test/support/lexicon_rollback_process_probe.dart';
import '../test_support/app_state_test_doubles.dart';

// Explicit Flutter test target for the Windows process controller.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'rehearsal selection survives process interruption',
    () async {
      final env = Platform.environment;
      final root = env['LEXICON_SELECTION_PROCESS_ROOT'];
      final phase = env['LEXICON_SELECTION_PROCESS_PHASE'];
      final point = env['LEXICON_SELECTION_PROCESS_POINT'];
      final nonce = env['LEXICON_SELECTION_PROCESS_NONCE'];
      final allowed = p.join(Directory.current.path, 'build', 'lcp');
      if (root == null ||
          !p.isWithin(allowed, root) ||
          await Directory(root).resolveSymbolicLinks() != root ||
          nonce == null ||
          !RegExp(r'^[0-9a-f]{32}$').hasMatch(nonce) ||
          !const [
            'forward-before',
            'forward-after',
            'rollback-before',
            'rollback-after',
          ].contains(point)) {
        throw StateError('Use the isolated selection process controller');
      }
      final rollback = point!.startsWith('rollback');
      final before = point.endsWith('before');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(channel, (_) async => root);
      final fixtureFile = File(p.join(root, 'fixture.json'));
      if (phase == 'prepare') {
        await writeReport(fixtureFile, await prepareFixture(root, rollback));
        return;
      }
      final fixture = await readRollbackEvidence(fixtureFile);
      final runtime = await openRuntime(root, fixture['legacy'] as String);
      final preview = await fixturePreview(root, fixture, rollback);
      final request = fixture['request'] as String;
      final selected = preview.expectedGeneration + 1;
      final prior = preview.expectedGeneration;
      final marker = File(p.join(root, 'checkpoint.json'));
      final identity = {'nonce': nonce, 'point': point, 'pid': pid};
      if (phase == 'interrupt') {
        final checkpoint = {
          ...identity,
          'executable': Platform.resolvedExecutable,
          'generation': before ? prior : selected,
        };
        if (before) await writeReport(marker, checkpoint);
        expect(await confirm(runtime, preview, request), selected);
        if (before) fail('The reader barrier allowed an unexpected commit');
        await writeReport(marker, checkpoint);
        while (true) {
          sleep(const Duration(seconds: 1));
        }
      }
      if (phase != 'recover' && phase != 'reopen') {
        throw StateError('Unknown selection process phase');
      }
      final opening = await runtime.openLocation();
      expect(
        opening.generation,
        phase == 'recover' && before ? prior : selected,
      );
      if (opening.generation == prior) {
        final source = fixture['sourceDatabase'] as String;
        expect(opening.databasePath, source);
        expect(await rollbackFileSha256(source), preview.sourceSha256);
      }
      expect(await confirm(runtime, preview, request), selected);
      expect(await confirm(runtime, preview, request), selected);
      final location = await runtime.openLocation();
      expect(location.isRollbackRehearsal, rollback);
      expect(
        location.databasePath,
        p.join(preview.directory, 'application.sqlite'),
      );
      final owner = await runtime.acquireRehearsalRuntime();
      late final int? cursor;
      try {
        cursor = rollback
            ? await checkRollbackPractice(location, fixture, phase == 'recover')
            : null;
      } finally {
        owner.close();
      }
      expect(
        await rollbackFileSha256(fixture['sourceDatabase'] as String),
        preview.sourceSha256,
      );
      await writeReport(File(p.join(root, '$phase.json')), {
        ...identity,
        'phase': phase,
        'generationAtOpen': opening.generation,
        'generation': location.generation,
        'selectedDatabase': location.databasePath,
        'cursor': cursor,
      });
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

Future<void> writeReport(File file, Map<String, Object?> row) async {
  await file.create(exclusive: true);
  await file.writeAsString(jsonEncode(row), flush: true);
}

Future<LexiconRuntimeSelectionV2> openRuntime(String root, String legacy) =>
    LexiconRuntimeSelectionV2.open(
      root,
      initialDatabasePath: legacy,
      initialContentRoot: p.join(root, 'legacy-content'),
      initialLegacyRehearsal: true,
    );

Future<Map<String, Object?>> prepareFixture(String root, bool rollback) async {
  await File(p.join(root, '.practice-process-test')).create(exclusive: true);
  await Directory(p.join(root, 'legacy-content')).create();
  final input = await createRollbackProcessSource(
    root,
    beforePreparation: (path, _, _) async => sealRollbackProcessDatabase(path),
  );
  final legacy = input['source'] as String;
  final job = input['job'] as String;
  final runtime = await openRuntime(root, legacy);
  await resumeLexiconShadowAdoptionV2(job);
  final forward = await runtime.prepareForwardRehearsal(job);
  Map<String, Object?>? archived;
  LexiconRehearsalPreviewV2 preview = forward;
  if (rollback) {
    expect(
      await runtime.confirmForwardRehearsal(forward, const Uuid().v4()),
      2,
    );
    archived = await prepareAdoptedRollbackProcessFixture(root, input);
    preview = await runtime.prepareRollbackRehearsal(
      archived['candidate'] as String,
    );
  }
  sealRollbackProcessDatabase(p.join(root, 'lexicon-runtime.sqlite'));
  return {
    ...?archived,
    'legacy': legacy,
    'sourceDatabase': (await runtime.openLocation()).databasePath,
    'expectedGeneration': preview.expectedGeneration,
    'candidate': preview.directory,
    'sourceSha256': preview.sourceSha256,
    'databaseSha256': preview.databaseSha256,
    'manifestSha256': preview.manifestSha256,
    'request': const Uuid().v4(),
    'bookId': input['book'],
    'wordIds': input['ids'],
  };
}

Future<LexiconRehearsalPreviewV2> fixturePreview(
  String root,
  Map<String, Object?> fixture,
  bool rollback,
) async {
  final directory = await checkedRollbackPath(
    root,
    fixture['candidate'],
    directory: true,
  );
  final generation = fixture['expectedGeneration'] as int;
  final source = fixture['sourceSha256'] as String;
  final database = fixture['databaseSha256'] as String;
  final manifest = fixture['manifestSha256'] as String;
  return rollback
      ? LexiconRollbackRehearsalPreviewV2(
          directory: directory,
          expectedGeneration: generation,
          sourceSha256: source,
          databaseSha256: database,
          manifestSha256: manifest,
        )
      : LexiconForwardRehearsalPreviewV2(
          directory: directory,
          expectedGeneration: generation,
          sourceSha256: source,
          databaseSha256: database,
          manifestSha256: manifest,
        );
}

Future<int> confirm(
  LexiconRuntimeSelectionV2 runtime,
  LexiconRehearsalPreviewV2 preview,
  String request,
) => switch (preview) {
  LexiconRollbackRehearsalPreviewV2() => runtime.confirmRollbackRehearsal(
    preview,
    request,
  ),
  LexiconForwardRehearsalPreviewV2() => runtime.confirmForwardRehearsal(
    preview,
    request,
  ),
};

Future<int> checkRollbackPractice(
  LexiconRuntimeLocationV2 location,
  Map<String, Object?> fixture,
  bool submit,
) async {
  final database = await AppDatabaseService.openIsolated(location.databasePath);
  LexiconRollbackWordbookRepositoryV2? repository;
  AppState? state;
  try {
    repository = await LexiconRollbackWordbookRepositoryV2.open(
      database,
      p.dirname(location.databasePath),
      presentation: () => LexiconPresentationV2(
        revision: 'selection-process',
        fieldLabel: (key) => key,
      ),
    );
    final settings = SettingsService(database);
    state = AppState(
      database: database,
      settings: settings,
      playback: TrackingPlaybackService(),
      ambient: StubAmbientService(),
      asr: StubAsrService(),
      focusService: StubFocusService(database, settings: settings),
      wordbookRepository: repository,
    );
    if (submit) {
      await answerRollbackProcessQuestion(
        state,
        historicalSessionId,
        1,
        word: historicalSecondWord,
      );
    }
    final saved = await state.readPinnedPracticeRecovery(historicalSessionId);
    expect(saved.cursor, 2);
    final receipts = await state.readPinnedPracticeAnswers(saved);
    expect(receipts, hasLength(2));
    expect(
      sha256.convert(utf8.encode(receipts.first.payload)).toString(),
      fixture['historicalReceiptSha256'],
    );
    return saved.cursor;
  } finally {
    await state?.closePracticePersistence();
    await repository?.close();
    state?.dispose();
    database.dispose();
    await AppLogService.instance.flushForTest();
    AppLogService.instance.resetForTest();
  }
}

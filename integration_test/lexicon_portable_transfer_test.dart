import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/models/practice_recovery_context.dart';
import 'package:vocabulary_sleep_app/src/models/practice_session_submission.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_frozen_media_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/lexicon_backup_page.dart';

import 'support/learning_page_profile_support.dart';
import 'support/lexicon_real50k_application.dart';
import 'support/lexicon_runtime_session.dart';
import 'support/practice_process_sandbox.dart';

const _setting = 'backupPickerProbe';
const _sessionId = 'portable-transfer-flashcard';
const _studyId = 'e6756bd7-bff0-4f2a-a133-d98aaf1fc073';
const _frozen =
    '3d1f57c984978ef98a18378c8166c1cb8ede02c03eeb6aee7e2f121dfeee3e56';
const _active =
    '024f80bacc7b2ef24734fcab90543aec9fc34e582d06ff012a1c0c565064c759';
const _retained =
    'b9f1a5c1a640fbc39ee8c076766052f827196785af5378276395c2be45e37f3e';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  WidgetController.hitTestWarningShouldBeFatal = true;
  testWidgets(
    'portable v2 transfer between native Windows and Android',
    _runTransfer,
    timeout: const Timeout(Duration(minutes: 8)),
  );
}

String get _receiver => 'receiver-' + Platform.operatingSystem;

Future<void> _runTransfer(WidgetTester tester) async {
  expect(Platform.isWindows || Platform.isAndroid, isTrue);
  final scope = PracticeProcessSandbox.open();
  final root = scope.root.path;
  final phase = (await File(
    p.join(root, 'transfer-phase.txt'),
  ).readAsString()).trim();
  expect(
    phase,
    isIn(Platform.isWindows ? ['restore', 'export'] : ['restore', 'reopen']),
  );
  final restore = phase == 'restore';
  expect(File(scope.databasePath).existsSync(), !restore);

  final paths = PathProviderPlatform.instance;
  final secrets = FlutterSecureStoragePlatform.instance;
  final network = HttpOverrides.current;
  PathProviderPlatform.instance = scope;
  FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
  HttpOverrides.global = ProfileOfflineHttp();
  LexiconRuntimeSession? session;
  AppDependencies? app;
  try {
    final runtime = session = await LexiconRuntimeSession.open(
      root,
      packagePath: restore ? p.join(root, 'seed') : null,
    );
    if (restore) {
      configureLexiconProfile(runtime.database);
      runtime.database.setSetting(_setting, _receiver);
    }
    app = real50kDependencies(runtime.database, runtime);
    final state = await mountLexiconProfileApp(tester, app);
    if (restore) {
      await _receive(tester, root, runtime, state);
    } else {
      final restored = await _readRestored(root, runtime, state);
      if (Platform.isWindows) {
        await _appendAnswer(state);
        runtime.database.setSetting(_setting, 'returned-by-windows');
        final out = await Directory(p.join(root, 'o')).create();
        final backup = await state.backupLexiconApplication(out.path);
        expect(backup.packageCount, 2);
        _checkAnswer(runtime.database, state.words.single.id!);
        await _marker(root, 'exported', {
          ...restored,
          'backup': _relative(root, backup.directory),
          'databaseSha256': backup.databaseSha256,
          'cursor': 1,
        });
      } else {
        _checkAnswer(runtime.database, state.words.single.id!);
        await _marker(root, 'reopened', {...restored, 'cursor': 1});
      }
    }
  } finally {
    try {
      await tester.pumpWidget(const SizedBox.shrink());
      await app?.appState.closePracticePersistence();
      if (app == null) {
        await session?.close();
      } else {
        await session?.catalog.close();
        if (!app.appState.isDisposed) app.appState.dispose();
      }
    } finally {
      PathProviderPlatform.instance = paths;
      FlutterSecureStoragePlatform.instance = secrets;
      HttpOverrides.global = network;
    }
  }
  expect(tester.takeException(), isNull);
}

Future<void> _receive(
  WidgetTester tester,
  String root,
  LexiconRuntimeSession runtime,
  AppState state,
) async {
  expect(runtime.runtimeSelection.current.generation, 1);
  if (Platform.isWindows) {
    final incoming = Directory(p.join(root, 'i.lxb'));
    final preview = await state.previewLexiconApplicationRestore(incoming.path);
    expect(preview.packages, 2);
    expect(runtime.runtimeSelection.current.generation, 1);
    await incoming.rename(p.join(root, 'm.lxb'));
    expect(await incoming.exists(), isFalse);
    await state.confirmLexiconApplicationRestore(preview, const Uuid().v4());
  } else {
    await _receiveThroughAndroidPicker(tester, root, runtime);
  }
  expect(state.lexiconRestartRequired, isTrue);
  final selected = runtime.runtimeSelection.current;
  expect(selected.generation, 2);
  expect(runtime.database.getSetting(_setting), _receiver);
  final safety = (await Directory(
    runtime.runtimeSelection.safetyRoot,
  ).list().toList()).whereType<Directory>().single;
  await _marker(root, 'confirmed', {
    'generation': selected.generation,
    'database': _relative(root, selected.databasePath),
    'safety': _relative(root, safety.path),
  });
}

Future<void> _receiveThroughAndroidPicker(
  WidgetTester tester,
  String root,
  LexiconRuntimeSession runtime,
) async {
  Navigator.of(
    tester.element(find.byType(AppShell)),
  ).push<void>(MaterialPageRoute(builder: (_) => const LexiconBackupPage()));
  await tester.pumpAndSettle();
  final choose = find.byKey(const ValueKey('lexicon-backup-choose'));
  final error = find.byKey(const ValueKey('lexicon-backup-error'));
  await tester.tap(choose.hitTestable());
  await tester.pump();
  await _marker(root, 'pick');
  await profileUntil(
    tester,
    () => tester.widget<OutlinedButton>(choose).onPressed != null,
  );
  expect(error, findsNothing);
  expect(
    find.byKey(const ValueKey('lexicon-backup-statistics')),
    findsOneWidget,
  );
  expect(runtime.runtimeSelection.current.generation, 1);
  await _marker(root, 'preview');
  await profileUntil(
    tester,
    () => File(p.join(root, 'transfer-source-moved')).existsSync(),
  );
  final confirm = find.byKey(const ValueKey('lexicon-backup-confirm'));
  await tester.ensureVisible(confirm);
  await tester.tap(confirm.hitTestable());
  final restart = find.byKey(const ValueKey('lexicon-backup-restart'));
  await profileUntil(tester, () => restart.evaluate().isNotEmpty);
  expect(error, findsNothing);
}

Future<Map<String, Object?>> _readRestored(
  String root,
  LexiconRuntimeSession runtime,
  AppState state,
) async {
  final previous =
      jsonDecode(
            await File(p.join(root, 'transfer-confirmed.json')).readAsString(),
          )
          as Map;
  expect(pid, isNot(previous['pid']));
  expect(runtime.runtimeSelection.current.generation, 2);
  expect(_relative(root, runtime.database.dbPath), previous['database']);
  expect(
    runtime.database.getSetting(_setting),
    Platform.isWindows ? 'saved' : 'returned-by-windows',
  );
  final version = runtime.catalog.installedBookVersions().values.single;
  expect(version.packageId, _active);
  expect(runtime.catalog.bookGeneration(version.wordbookId), 2);
  final db = runtime.database.isolatedConnection;
  expect(
    db
        .select(
          'SELECT package_id FROM v2_content_packages ORDER BY package_id',
        )
        .map((row) => row['package_id']),
    [_active, _retained],
  );
  final book = state.wordbooks.singleWhere(
    (book) => book.id == version.wordbookId,
  );
  await state.selectWordbook(book);
  await state.loadSelectedWordbook();
  final summary = state.words.single;
  expect(summary.entryUid, _studyId);
  final detail = await runtime.catalog.hydrate(
    summary,
    fieldLabel: (key) => key,
  );
  expect(detail!.word, 'gift');
  final content = runtime.catalog.installer.root;
  expect(p.isWithin(root, content), isTrue);
  expect(await File(lexiconFrozenMediaPathV2(content, _frozen)).readAsBytes(), [
    0,
    1,
    2,
    255,
  ]);
  return {
    'generation': 2,
    'database': previous['database'],
    'studyId': summary.entryUid,
    'wordId': summary.id,
    'package': version.packageId,
  };
}

Future<void> _appendAnswer(AppState state) async {
  final snapshot = await state.capturePinnedPracticeContent(
    wordbookId: state.selectedWordbook!.id,
    orderedIds: [state.words.single.id!],
  );
  await state.launchPinnedPracticeSession(
    context: PracticeRecoveryContext.pinned(
      sessionId: _sessionId,
      title: 'Portable transfer test',
      contentSnapshot: snapshot,
    ),
    view: const PracticeSessionPreferences().toJsonMap(),
  );
  final controller = await state.openPinnedPracticeSession(_sessionId);
  try {
    await controller.prepare();
    expect(controller.checkpoint.cursor, 0);
    await controller.submit(
      PracticeSessionSubmission(
        question: controller.question!,
        entry: controller.currentWord!,
        remembered: true,
        createdAt: DateTime.now(),
        recoveryView: controller.checkpoint.view,
        contentSnapshotId: snapshot.id,
      ),
    );
    expect(controller.checkpoint.cursor, 1);
  } finally {
    await controller.close();
  }
}

void _checkAnswer(AppDatabaseService database, int wordId) {
  final db = database.isolatedConnection;
  expect(
    db
        .select('SELECT session_id,total,cursor FROM practice_sessions')
        .single
        .values,
    [_sessionId, 1, 1],
  );
  expect(
    db
        .select(
          'SELECT session_id,question_index FROM practice_answer_receipts',
        )
        .single
        .values,
    [_sessionId, 0],
  );
  expect(
    db
        .select('SELECT word_id,event_kind FROM word_memory_events')
        .single
        .values,
    [wordId, 'remembered'],
  );
  expect(database.getWordMemoryProgress(wordId)!.timesCorrect, 1);
}

String _relative(String root, String path) =>
    p.relative(path, from: root).replaceAll(r'\', '/');

Future<void> _marker(
  String root,
  String name, [
  Map<String, Object?> fields = const {},
]) async {
  final file = File(p.join(root, 'transfer-$name.json'));
  expect(await file.exists(), isFalse);
  final staged = await File(file.path + '.pending').create(exclusive: true);
  await staged.writeAsString(
    jsonEncode({'pid': pid, 'platform': Platform.operatingSystem, ...fields}),
    flush: true,
  );
  await staged.rename(file.path);
}

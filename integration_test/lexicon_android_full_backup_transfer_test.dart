import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/lexicon_backup_page.dart';

import 'support/learning_page_profile_support.dart';
import 'support/lexicon_real50k_application.dart';
import 'support/lexicon_runtime_session.dart';
import 'support/practice_process_sandbox.dart';

const _wait = Duration(minutes: 50);
const _setting = 'fullDirectoryPortableReceiver';
const _note = 'before-windows-transfer';
const _sourceSha =
    '10fe040fa5a9cadaef9a22e85ab780c5baf7bb01a5ac91afbb9aec65cf19178e';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  WidgetController.hitTestWarningShouldBeFatal = true;
  testWidgets(
    'Windows full directory backup through Android DocumentsUI',
    _run,
    timeout: const Timeout(Duration(minutes: 85)),
  );
}

Future<void> _run(WidgetTester tester) async {
  if (!Platform.isAndroid || !kProfileMode) {
    throw StateError('Use Android Profile');
  }
  final scope = PracticeProcessSandbox.open();
  final root = scope.root.path;
  final phase = (await File(
    p.join(root, 'full-transfer-phase'),
  ).readAsString()).trim();
  expect(phase, isIn(['restore', 'reopen']));
  final restoring = phase == 'restore';
  expect(File(scope.databasePath).existsSync(), !restoring);
  final paths = PathProviderPlatform.instance;
  final secrets = FlutterSecureStoragePlatform.instance;
  final network = HttpOverrides.current;
  PathProviderPlatform.instance = scope;
  FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
  HttpOverrides.global = ProfileOfflineHttp();
  LexiconRuntimeSession? session;
  AppDependencies? app;
  try {
    final open = Stopwatch()..start();
    final runtime = session = await LexiconRuntimeSession.open(
      root,
      packagePath: restoring ? p.join(root, 'seed') : null,
    );
    final openMicros = open.elapsedMicroseconds;
    if (restoring) {
      configureLexiconProfile(runtime.database);
      runtime.database.setSetting(_setting, _note);
      app = real50kDependencies(runtime.database, runtime);
      await mountLexiconProfileApp(tester, app);
      await _restore(tester, root, runtime);
    } else {
      await _reopen(root, runtime, openMicros);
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

Future<void> _restore(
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
  final preview = Stopwatch()..start();
  await tester.tap(choose.hitTestable());
  await tester.pump();
  await _marker(root, 'pick', {});
  await profileUntil(
    tester,
    () => tester.widget<OutlinedButton>(choose).onPressed != null,
    timeout: _wait,
  );
  expect(error, findsNothing);
  expect(runtime.runtimeSelection.current.generation, 1);
  expect(
    find.byKey(const ValueKey('lexicon-backup-statistics')),
    findsOneWidget,
  );
  await _marker(root, 'preview', {
    'previewMicros': preview.elapsedMicroseconds,
  });
  await profileUntil(
    tester,
    () => File(p.join(root, 'full-transfer-source-moved')).existsSync(),
  );
  final confirm = find.byKey(const ValueKey('lexicon-backup-confirm'));
  final restart = find.byKey(const ValueKey('lexicon-backup-restart'));
  await tester.ensureVisible(confirm);
  final clock = Stopwatch()..start();
  await tester.tap(confirm.hitTestable());
  await profileUntil(
    tester,
    () => error.evaluate().isNotEmpty || restart.evaluate().isNotEmpty,
    timeout: _wait,
  );
  expect(error, findsNothing);
  expect(runtime.database.getSetting(_setting), _note);
  final location = runtime.runtimeSelection.current;
  final safety = Directory(
    runtime.runtimeSelection.safetyRoot,
  ).listSync().whereType<Directory>().single;
  await _marker(root, 'confirmed', {
    'confirmMicros': clock.elapsedMicroseconds,
    'generation': location.generation,
    'database': p.relative(location.databasePath, from: root),
    'safety': p.relative(safety.path, from: root),
  });
}

Future<void> _reopen(
  String root,
  LexiconRuntimeSession runtime,
  int openMicros,
) async {
  final path = File(p.join(root, 'full-transfer-confirmed.json'));
  final prior = jsonDecode(await path.readAsString()) as Map;
  final location = runtime.runtimeSelection.current;
  expect(pid, isNot(prior['pid']));
  expect(location.generation, 2);
  expect(p.relative(runtime.database.dbPath, from: root), prior['database']);
  expect(runtime.database.getSetting(_setting), isNull);
  final receipt =
      jsonDecode(
            await File(
              p.join(p.dirname(runtime.database.dbPath), 'restored_from.json'),
            ).readAsString(),
          )
          as Map;
  expect(receipt['source_database_sha256'], _sourceSha);
  final catalogClock = Stopwatch()..start();
  final versions = runtime.catalog.installedBookVersions();
  expect(versions, hasLength(967));
  final details = <Map<String, Object?>>[];
  for (final entry in versions.entries) {
    final version = entry.value;
    final summary = runtime.database
        .getWordsLite(version.wordbookId, limit: 1)
        .single;
    final word = (await runtime.catalog.hydrate(
      summary,
      fieldLabel: (key) => key,
    ))!;
    expect(word.id, summary.id);
    expect(word.entryUid, summary.entryUid);
    expect(word.word, summary.word);
    details.add({
      'bookId': entry.key,
      'packageId': version.packageId,
      'wordId': word.id,
      'studyId': word.entryUid,
      'headword': word.word,
    });
  }
  await _marker(root, 'reopened', {
    'openMicros': openMicros,
    'readBooksMicros': catalogClock.elapsedMicroseconds,
    'generation': location.generation,
    'database': prior['database'],
    'details': details,
  });
}

Future<void> _marker(
  String root,
  String phase,
  Map<String, Object?> fields,
) async {
  final path = p.join(root, 'full-transfer-$phase.json');
  expect(File(path).existsSync(), isFalse);
  final temporary = await File('$path.pending').create(exclusive: true);
  await temporary.writeAsString(
    jsonEncode({'pid': pid, ...fields}),
    flush: true,
  );
  await temporary.rename(path);
}

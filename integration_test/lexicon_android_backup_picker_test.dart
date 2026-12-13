import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:uuid/uuid.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/models/word_entry.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_frozen_media_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_package_directory_selection.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/lexicon_backup_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_detail_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_editor_page.dart';

import '../test/support/lexicon_local_media_fixture.dart';
import 'support/learning_page_profile_support.dart';
import 'support/lexicon_real50k_application.dart';
import 'support/lexicon_runtime_session.dart';
import 'support/practice_process_sandbox.dart';

part 'support/lexicon_backup_picker_local_media.dart';

const _setting = 'backupPickerProbe';
const _payload = [0, 1, 2, 255];
const _localMedia = bool.fromEnvironment('LEXICON_BACKUP_PICKER_LOCAL_MEDIA');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  WidgetController.hitTestWarningShouldBeFatal = true;
  testWidgets(
    'Android system directory exports and restores a portable backup',
    (tester) async {
      expect(Platform.isAndroid, isTrue);
      final sandbox = PracticeProcessSandbox.open();
      final root = sandbox.root.path;
      final phase = (await File(
        p.join(root, '.backup-picker-phase.txt'),
      ).readAsString()).trim();
      expect(phase, isIn(['pick', 'reopen']));
      final paths = PathProviderPlatform.instance;
      final secrets = FlutterSecureStoragePlatform.instance;
      final network = HttpOverrides.current;
      PathProviderPlatform.instance = sandbox;
      FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
      HttpOverrides.global = ProfileOfflineHttp();
      LexiconRuntimeSession? session;
      AppDependencies? app;
      try {
        final runtime = session = await LexiconRuntimeSession.open(
          root,
          packagePath: phase == 'pick'
              ? const String.fromEnvironment('LEXICON_MEDIA_BASELINE')
              : null,
        );
        if (phase == 'pick') {
          configureLexiconProfile(runtime.database);
          await _createBackups(root, runtime);
          app = real50kDependencies(runtime.database, runtime);
          await mountLexiconProfileApp(tester, app);
          if (_localMedia) await _attachLocalMedia(tester, root, runtime);
          Navigator.of(tester.element(find.byType(AppShell))).push<void>(
            MaterialPageRoute(builder: (_) => const LexiconBackupPage()),
          );
          await tester.pumpAndSettle();
          await _exportThroughPicker(tester, root, runtime);
          await _restoreThroughPicker(tester, root, runtime);
        } else {
          if (_localMedia) {
            app = real50kDependencies(runtime.database, runtime);
            await mountLexiconProfileApp(tester, app);
          }
          await _verifyReopen(tester, root, runtime);
        }
      } finally {
        await app?.appState.closePracticePersistence();
        await session?.catalog.close();
        await tester.pumpWidget(const SizedBox.shrink());
        if (app != null && !app.appState.isDisposed) app.appState.dispose();
        if (app == null) session?.database.dispose();
        PathProviderPlatform.instance = paths;
        FlutterSecureStoragePlatform.instance = secrets;
        HttpOverrides.global = network;
      }
    },
    timeout: const Timeout(Duration(minutes: 12)),
  );
}

Future<void> _createBackups(String root, LexiconRuntimeSession runtime) async {
  final book = runtime.catalog.installedBookVersions().entries.single;
  final source = await Directory(
    const String.fromEnvironment('LEXICON_MEDIA_FIXTURE'),
  ).resolveSymbolicLinks();
  final update = await runtime.catalog.updateBook(
    source,
    wordbookId: book.value.wordbookId,
    expectedGeneration: 1,
    requestId: const Uuid().v4(),
  );
  expect(runtime.catalog.bookGeneration(book.value.wordbookId), 2);
  final out = await Directory(p.join(root, 'portable')).create();
  runtime.database.setSetting(_setting, 'saved');
  final v1 = await runtime.catalog.backupApplication(out.path);
  final mediaSha = sha256.convert(_payload).toString();
  final frozen = File(
    lexiconFrozenMediaPathV2(runtime.catalog.installer.root, mediaSha),
  );
  await frozen.parent.create();
  await frozen.writeAsBytes(_payload, flush: true);
  final db = runtime.database.isolatedConnection;
  if (!hasLexiconFrozenMediaV2(db)) createLexiconFrozenMediaSchemaV2(db);
  db.execute('INSERT INTO v2_frozen_media VALUES (?,?,?,?,?,?)', [
    1,
    book.key,
    'file',
    'fixture://portable-backup',
    mediaSha,
    _payload.length,
  ]);
  final v2 = await runtime.catalog.backupApplication(out.path);
  expect([v1.packageCount, v2.packageCount], [2, 2]);
  runtime.database.setSetting(_setting, 'current');
  await _marker(root, 'prepared', {
    'v1': p.relative(v1.directory, from: root),
    'v2': p.relative(v2.directory, from: root),
    'book': book.key,
    'activePackage': update.packageId,
    'frozen': mediaSha,
  });
}

Future<void> _exportThroughPicker(
  WidgetTester tester,
  String root,
  LexiconRuntimeSession runtime,
) async {
  final create = find.byKey(const ValueKey('lexicon-backup-create'));
  final created = find.byKey(const ValueKey('lexicon-backup-created'));
  final createError = find.byKey(const ValueKey('lexicon-backup-error'));
  await tester.tap(create.hitTestable());
  await tester.pump();
  await _marker(root, 'export-cancel');
  await profileUntil(
    tester,
    () => tester.widget<OutlinedButton>(create).onPressed != null,
  );
  expect(created, findsNothing);
  expect(createError, findsNothing);

  final chooseFault = LexiconPackageDirectorySelection.pickBackupDestination(
    'Backup fault probe',
  );
  await _marker(root, 'export-fault');
  final destination = (await chooseFault)!;
  late final String failed;
  try {
    final prepared = await runtime.catalog.backupApplication(destination.path);
    failed = p.basename(prepared.directory);
    final file = File(
      lexiconFrozenMediaPathV2(
        prepared.contentRoot,
        sha256.convert(_payload).toString(),
      ),
    );
    await file.writeAsBytes(List.filled(_payload.length, 0), flush: true);
    await expectLater(
      destination.publishBackup(prepared),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'directory_write_failed',
        ),
      ),
    );
  } finally {
    await destination.release();
  }
  await _marker(root, 'export-failed', {'directory': failed});

  runtime.database.setSetting(_setting, 'saved');
  await tester.tap(create.hitTestable());
  await tester.pump();
  await _marker(root, 'export-pick');
  await profileUntil(
    tester,
    () => tester.widget<OutlinedButton>(create).onPressed != null,
  );
  expect(created, findsOneWidget);
  expect(createError, findsNothing);
  final display = tester
      .widget<SelectableText>(find.byType(SelectableText))
      .data!;
  runtime.database.setSetting(_setting, 'current');
  await _marker(root, 'exported', {
    'display': display,
    'directory': p.basename(display),
  });
}

Future<void> _restoreThroughPicker(
  WidgetTester tester,
  String root,
  LexiconRuntimeSession runtime,
) async {
  final choose = find.byKey(const ValueKey('lexicon-backup-choose'));
  final confirm = find.byKey(const ValueKey('lexicon-backup-confirm'));
  final error = find.byKey(const ValueKey('lexicon-backup-error'));
  for (final choice in [
    'cancel',
    'v1',
    'missing',
    'v2',
    if (_localMedia) 'v3',
  ]) {
    await tester.tap(choose.hitTestable());
    await tester.pump();
    await _marker(root, choice);
    await profileUntil(
      tester,
      () => tester.widget<OutlinedButton>(choose).onPressed != null,
    );
    expect(
      find.byKey(const ValueKey('lexicon-backup-statistics')),
      const ['v1', 'v2', 'v3'].contains(choice) ? findsOneWidget : findsNothing,
    );
    expect(error, choice == 'missing' ? findsOneWidget : findsNothing);
    expect(runtime.runtimeSelection.current.generation, 1);
  }
  await _marker(root, 'preview');
  await profileUntil(
    tester,
    () => File(p.join(root, 'backup-picker-source-moved')).existsSync(),
  );
  await tester.ensureVisible(confirm);
  await tester.tap(confirm.hitTestable());
  await profileUntil(
    tester,
    () => find
        .byKey(const ValueKey('lexicon-backup-restart'))
        .evaluate()
        .isNotEmpty,
  );
  final selected = runtime.runtimeSelection.current;
  expect(selected.generation, 2);
  expect(runtime.database.getSetting(_setting), 'current');
  await _marker(root, 'confirmed', {
    'generation': selected.generation,
    'database': p.relative(selected.databasePath, from: root),
    if (_localMedia)
      'safety': p.relative(
        Directory(
          runtime.runtimeSelection.safetyRoot,
        ).listSync().whereType<Directory>().single.path,
        from: root,
      ),
  });
}

Future<void> _verifyReopen(
  WidgetTester tester,
  String root,
  LexiconRuntimeSession runtime,
) async {
  final confirmed =
      jsonDecode(
            await File(
              p.join(root, 'backup-picker-confirmed.json'),
            ).readAsString(),
          )
          as Map;
  final prepared =
      jsonDecode(
            await File(
              p.join(root, 'backup-picker-prepared.json'),
            ).readAsString(),
          )
          as Map;
  expect(pid, isNot(confirmed['pid']));
  expect(runtime.runtimeSelection.current.generation, 2);
  expect(
    p.relative(runtime.database.dbPath, from: root),
    confirmed['database'],
  );
  expect(runtime.database.getSetting(_setting), 'saved');
  final version = runtime.catalog.installedBookVersions()[prepared['book']]!;
  expect(version.packageId, prepared['activePackage']);
  final summary = runtime.database
      .getWordsLite(version.wordbookId, limit: 1)
      .single;
  final details = (await runtime.catalog.hydrate(
    summary,
    fieldLabel: (key) => key,
  ))!;
  expect(details.word, 'gift');
  final frozen = lexiconFrozenMediaPathV2(
    runtime.catalog.installer.root,
    prepared['frozen'] as String,
  );
  expect(await File(frozen).readAsBytes(), _payload);
  await _marker(root, 'reopened', {
    'generation': 2,
    'studyId': summary.entryUid,
    if (_localMedia)
      'localMedia': await _verifyLocalMedia(tester, root, runtime, details),
  });
}

Future<void> _marker(
  String root,
  String name, [
  Map<String, Object?> fields = const {},
]) async {
  final file = File(p.join(root, 'backup-picker-$name.json'));
  expect(await file.exists(), isFalse);
  final staging = await File('${file.path}.pending').create(exclusive: true);
  await staging.writeAsString(jsonEncode({'pid': pid, ...fields}), flush: true);
  await staging.rename(file.path);
}

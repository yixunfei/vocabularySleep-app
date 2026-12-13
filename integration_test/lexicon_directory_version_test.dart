import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_overlay_v2.dart';
import 'package:vocabulary_sleep_app/src/models/word_memory_progress.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_local_directory_v2.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/lexicon_book_update_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/lexicon_local_directory_page.dart';

import 'support/learning_page_profile_support.dart';
import 'support/lexicon_real50k_application.dart';
import 'support/lexicon_runtime_session.dart';
import 'support/practice_process_sandbox.dart';

const _bookId = 'c63a463d-14f3-5f45-8863-288111389c60';
const _note = 'isolated directory version note';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  WidgetController.hitTestWarningShouldBeFatal = true;
  testWidgets(
    'Offline directory updates an installed book and keeps the held content',
    _acceptVersion,
    timeout: const Timeout(Duration(minutes: 8)),
  );
}

Future<void> _acceptVersion(WidgetTester tester) async {
  final sandbox = PracticeProcessSandbox.open();
  final phase = practiceProcessSetting('PRACTICE_PROCESS_TEST_PHASE');
  expect(
    phase,
    isIn([
      'install',
      'reopen',
      'interrupt',
      'retry',
      'committed',
      'android-picker',
    ]),
  );
  final picker = phase == 'android-picker';
  if (picker) expect(Platform.isAndroid, isTrue);
  final recordedPhase = picker ? 'install' : phase;
  final interrupt = phase == 'interrupt';
  final install = recordedPhase == 'install' || interrupt;
  final shouldApply = install || phase == 'retry';
  final faultRun = interrupt || phase == 'retry' || phase == 'committed';
  expect(await File(sandbox.databasePath).exists(), !install);
  final fixture =
      Platform.environment['LEXICON_DIRECTORY_FIXTURE'] ??
      const String.fromEnvironment('LEXICON_DIRECTORY_FIXTURE');
  final fixtureSha =
      Platform.environment['LEXICON_DIRECTORY_FIXTURE_SHA256'] ??
      const String.fromEnvironment('LEXICON_DIRECTORY_FIXTURE_SHA256');
  final baseline =
      Platform.environment['LEXICON_DIRECTORY_BASELINE'] ??
      const String.fromEnvironment('LEXICON_DIRECTORY_BASELINE');
  final baselineSha =
      Platform.environment['LEXICON_DIRECTORY_BASELINE_SHA256'] ??
      const String.fromEnvironment('LEXICON_DIRECTORY_BASELINE_SHA256');
  final directory = await LexiconLocalDirectoryV2.open(
    fixture,
    expectedSha256: fixtureSha,
  );
  final latest = await directory.resolvePackage(_bookId);
  final metadata = jsonDecode(await File(fixture).readAsString()) as Map;
  final samples = (metadata['reviewedGlosses'] as List)
      .cast<Map<String, dynamic>>()
      .where((row) => row['bookId'] == _bookId)
      .toList();
  expect(samples, hasLength(7));
  final priorFile = File(
    p.join(
      sandbox.root.path,
      faultRun
          ? 'directory-update-interrupted-seed.json'
          : 'directory-update-install.json',
    ),
  );
  final output = File(
    p.join(sandbox.root.path, 'directory-update-$recordedPhase.json'),
  );
  expect(await output.exists(), isFalse);
  final paths = PathProviderPlatform.instance;
  final secrets = FlutterSecureStoragePlatform.instance;
  final network = HttpOverrides.current;
  PathProviderPlatform.instance = sandbox;
  FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
  HttpOverrides.global = ProfileOfflineHttp();
  LexiconRuntimeSession? runtime;
  AppDependencies? app;
  try {
    runtime = await LexiconRuntimeSession.open(sandbox.root.path);
    final Map<String, dynamic> previous;
    if (install) {
      configureLexiconProfile(runtime.database);
      final older = await LexiconLocalDirectoryV2.open(
        baseline,
        expectedSha256: baselineSha,
      );
      final seed = await older.resolvePackage(_bookId);
      expect(seed.packageId, isNot(latest.packageId));
      final id = await runtime.catalog.installNewBook(
        seed.path,
        name: seed.book.name,
        glossLanguage: seed.book.glossLanguage,
        expectedPackageId: seed.packageId,
      );
      previous = {'wordbookId': id, 'originalPackageId': seed.packageId};
    } else {
      previous = (jsonDecode(await priorFile.readAsString()) as Map)
          .cast<String, dynamic>();
      expect(previous['pid'], isNot(pid));
    }
    final wordbookId = previous['wordbookId'] as int;
    app = real50kDependencies(
      runtime.database,
      runtime,
      offlineDirectory: directory,
    );
    final state = await mountLexiconProfileApp(tester, app);
    await _loadBook(state, wordbookId);
    final position = samples.first['position'] as int;
    final word = state.words[position];
    if (install) {
      expect((await state.wordDetailsForEntry(word)).displayMeaning, '无');
      await state.saveLexiconEditDraft(await state.loadLexiconEditDraft(word), [
        LexiconOverlayOp.set(['extensions', 'directoryProbeNote'], _note),
      ], eventId: 'directory-probe-note');
      runtime.database.upsertWordMemoryProgress(
        WordMemoryProgress(wordId: word.id!, timesPlayed: 7),
      );
      final snapshot = await state.capturePinnedPracticeContent(
        wordbookId: wordbookId,
        orderedIds: [word.id!],
      );
      previous['snapshotId'] = snapshot.id;
      previous['wordId'] = word.id;
    }
    if (faultRun) {
      final db = runtime.database.isolatedConnection;
      expect(db.select('SELECT * FROM v2_app_import_rows'), isEmpty);
      expect(
        db.select("SELECT * FROM v2_app_import_jobs WHERE status!='complete'"),
        isEmpty,
      );
      if (phase == 'retry') {
        expect(runtime.catalog.bookGeneration(wordbookId), 1);
        expect(
          runtime.catalog.installedBookVersions()[_bookId]!.packageId,
          previous['originalPackageId'],
        );
        expect((await state.wordDetailsForEntry(word)).displayMeaning, '无');
        expect(db.select('SELECT * FROM v2_app_updates'), isEmpty);
      }
    }
    if (interrupt) {
      await priorFile.create(exclusive: true);
      await priorFile.writeAsString(
        jsonEncode({...previous, 'pid': pid}),
        flush: true,
      );
    }
    if (picker) {
      await _verifyAndroidSystemPicker(
        tester,
        sandbox,
        wordbookId,
        samples.length,
      );
    } else {
      await _verifyUpdatePage(
        tester,
        directory,
        latest.book,
        runtime,
        wordbookId,
        shouldApply,
        samples.length,
        beforeConfirm: interrupt ? () => _interruptGate(tester, sandbox) : null,
      );
    }
    expect(interrupt, isFalse, reason: 'Interrupt phase should be terminated');
    await _loadBook(state, wordbookId);
    final details = <Map<String, Object?>>[];
    for (final row in samples) {
      final item = state.words[row['position'] as int];
      final draft = await state.loadLexiconEditDraft(item);
      final detail = await state.wordDetailsForEntry(item);
      expect(detail.displayMeaning, row['meaning']);
      expect(draft.upstream.revision, row['revision']);
      details.add({
        'wordId': item.id,
        'studyId': item.entryUid,
        'revision': draft.upstream.revision,
        'meaning': detail.displayMeaning,
      });
    }
    expect(runtime.catalog.bookGeneration(wordbookId), 2);
    expect(
      runtime.catalog.installedBookVersions()[_bookId]!.packageId,
      latest.packageId,
    );
    final updated = state.words[position];
    expect(updated.id, previous['wordId']);
    final note =
        ((await state.loadLexiconEditDraft(updated)).current.data['extensions']
            as Map)['directoryProbeNote'];
    expect(note, _note);
    final progress = runtime.database
        .getWordMemoryProgress(updated.id!)!
        .timesPlayed;
    expect(progress, 7);
    final fixed = (await runtime.catalog.readPracticeContent(
      previous['snapshotId'] as String,
      fieldLabel: (key) => key,
    )).single;
    expect(fixed.packageId, previous['originalPackageId']);
    expect(fixed.word.displayMeaning, '无');
    expect(fixed.word.id, updated.id);
    expect(tester.takeException(), isNull);
    await output.create(exclusive: true);
    await output.writeAsString(
      jsonEncode({
        ...previous,
        'phase': recordedPhase,
        'pid': pid,
        'platform': Platform.operatingSystem,
        if (picker) 'entryPoint': 'android-system-directory-picker',
        'fixtureSha256': fixtureSha,
        'packageId': latest.packageId,
        'generation': 2,
        'note': note,
        'timesPlayed': progress,
        'fixedMeaning': fixed.word.displayMeaning,
        'details': details,
      }),
      flush: true,
    );
  } finally {
    await app?.appState.closePracticePersistence();
    await runtime?.catalog.close();
    await tester.pumpWidget(const SizedBox.shrink());
    if (app != null && !app.appState.isDisposed) app.appState.dispose();
    if (app == null) runtime?.database.dispose();
    PathProviderPlatform.instance = paths;
    FlutterSecureStoragePlatform.instance = secrets;
    HttpOverrides.global = network;
  }
}

Future<void> _loadBook(AppState state, int id) async {
  await state.selectWordbook(
    state.wordbooks.singleWhere((book) => book.id == id),
  );
  await state.loadSelectedWordbook();
}

Future<void> _verifyAndroidSystemPicker(
  WidgetTester tester,
  PracticeProcessSandbox sandbox,
  int wordbookId,
  int revisions,
) async {
  final shell = tester.element(find.byType(AppShell));
  Navigator.of(shell).push<void>(
    MaterialPageRoute(
      builder: (_) => LexiconBookUpdatePage(wordbookId: wordbookId),
    ),
  );
  await tester.pumpAndSettle();
  final choose = find.byKey(const ValueKey('lexicon-update-choose'));
  final apply = find.byKey(const ValueKey('lexicon-update-apply'));
  final loading = find.byKey(const ValueKey('lexicon-update-loading'));
  final error = find.byKey(const ValueKey('lexicon-update-error'));
  Future<void> signal(String suffix) async {
    await File(
      p.join(sandbox.root.path, 'android-picker-$suffix.json'),
    ).writeAsString(jsonEncode({'pid': pid}), flush: true);
  }

  for (final scenario in ['cancel', 'invalid', 'valid']) {
    await tester.tap(choose.hitTestable());
    await tester.pump();
    expect(loading, findsOneWidget);
    await signal(scenario);
    await profileUntil(
      tester,
      () => loading.evaluate().isEmpty,
      timeout: const Duration(minutes: 2),
    );
    expect(error, scenario == 'invalid' ? findsOneWidget : findsNothing);
    expect(apply, scenario == 'valid' ? findsOneWidget : findsNothing);
  }
  expect(find.text('LexiconValid'), findsOneWidget);
  final changed = find.byKey(const ValueKey('lexicon.update.changed'));
  expect(tester.widget<Text>(changed).data, '$revisions');
  await signal('preview');
  final removed = File(
    p.join(sandbox.root.path, 'android-picker-source-removed'),
  );
  await profileUntil(tester, removed.existsSync);
  await tester.tap(apply.hitTestable());
  final done = find.byKey(const ValueKey('lexicon-update-done'));
  await profileUntil(
    tester,
    () => done.evaluate().isNotEmpty,
    timeout: const Duration(minutes: 3),
  );
  expect(error, findsNothing);
  await tester.tap(done.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _verifyUpdatePage(
  WidgetTester tester,
  LexiconLocalDirectoryV2 directory,
  LexiconDirectoryBookV2 book,
  LexiconRuntimeSession runtime,
  int wordbookId,
  bool install,
  int revisions, {
  Future<void> Function()? beforeConfirm,
}) async {
  final shell = tester.element(find.byType(AppShell));
  Navigator.of(shell).push<void>(
    MaterialPageRoute(builder: (_) => LexiconLocalDirectoryPage(directory)),
  );
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey('lexicon-directory-search')),
    book.name,
  );
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  final action = find.byKey(
    const ValueKey('lexicon-directory-update:$_bookId'),
  );
  final status = find.byKey(
    const ValueKey('lexicon-directory-status:$_bookId'),
  );
  expect(status, findsOneWidget);
  expect(action, install ? findsOneWidget : findsNothing);
  if (!install) return;
  final apply = find.byKey(const ValueKey('lexicon-update-apply'));
  await tester.tap(action.hitTestable());
  await profileUntil(
    tester,
    () => apply.evaluate().isNotEmpty,
    timeout: const Duration(minutes: 3),
  );
  expect(runtime.catalog.bookGeneration(wordbookId), 1);
  final changed = find.byKey(const ValueKey('lexicon.update.changed'));
  expect(tester.widget<Text>(changed).data, '$revisions');
  await beforeConfirm?.call();
  await tester.tap(apply.hitTestable());
  final done = find.byKey(const ValueKey('lexicon-update-done'));
  await profileUntil(
    tester,
    () => done.evaluate().isNotEmpty,
    timeout: const Duration(minutes: 3),
  );
  await tester.tap(done.hitTestable());
  await tester.pumpAndSettle();
  expect(status, findsOneWidget);
  expect(action, findsNothing);
}

Future<void> _interruptGate(
  WidgetTester tester,
  PracticeProcessSandbox sandbox,
) async {
  var info = await developer.Service.getInfo();
  if (info.serverWebSocketUri == null) {
    info = await developer.Service.controlWebServer(
      enable: true,
      silenceOutput: true,
    );
  }
  final uri = info.serverWebSocketUri;
  if (uri == null) throw StateError('Debug VM service unavailable');
  final path = p.join(sandbox.root.path, 'directory-fault-ready.json');
  final temporary = File('$path.tmp');
  await temporary.writeAsString(
    jsonEncode({
      'pid': pid,
      'executable': Platform.resolvedExecutable,
      'vm_service': uri.toString(),
    }),
    flush: true,
  );
  await temporary.rename(path);
  await profileUntil(
    tester,
    () => File(p.join(sandbox.root.path, 'directory-fault-go')).existsSync(),
  );
}

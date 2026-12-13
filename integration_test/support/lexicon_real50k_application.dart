import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/app/app_bootstrap.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/app/app_root.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/models/app_home_tab.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_package_manifest_v2.dart';
import 'package:vocabulary_sleep_app/src/models/settings_dto.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_local_directory_v2.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/state/app_state.dart';
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/ui_copy.dart';

import 'learning_page_profile_support.dart';
import 'lexicon_real50k_metrics.dart';
import 'lexicon_runtime_session.dart';
import 'practice_process_sandbox.dart';

enum LexiconScaleDataset {
  real50k(
    50000,
    'ECDICT real 50k profile',
    '33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d',
    '8e2865f7d0fdd8e27cf43a919e9563252a25d93f667f933a5fc6593bb1e66537',
  ),
  bundled15k(
    15000,
    'Bundled English 15k profile',
    '38fb7fdc1aea419a9f18bdba3cab97748f308240f0f0b96fb2823c01670870ca',
    '388646962662f907bff57b16efba9af93e9db293d078d7294f1beabb6a73386f',
  );

  const LexiconScaleDataset(
    this.count,
    this.bookName,
    this.sourceSha256,
    this.packageSha256,
  );

  final int count;
  final String bookName;
  final String sourceSha256;
  final String packageSha256;
}

Future<LexiconRuntimeSession?> openReal50kCatalog(
  PracticeProcessSandbox sandbox,
  bool canonical,
  LexiconReal50kMetrics metrics, {
  bool compactReferences = false,
}) => canonical
    ? metrics.measure(
        'openDatabase',
        () => LexiconRuntimeSession.open(
          sandbox.root.path,
          compactReferences: compactReferences,
        ),
      )
    : Future<LexiconRuntimeSession?>.value();

Future<AppDatabaseService> openReal50kLegacy(
  PracticeProcessSandbox sandbox,
  bool install,
) async {
  final support = await sandbox.getApplicationSupportPath();
  final resolved = await Directory(support!).resolveSymbolicLinks();
  if (!p.isWithin(sandbox.root.path, resolved)) {
    throw StateError('Database support escapes the marked profile root');
  }
  return install
      ? AppDatabaseService.createIsolated(sandbox.databasePath)
      : AppDatabaseService.openIsolated(sandbox.databasePath);
}

Future<void> validateScaleSeed(
  String source,
  bool canonical,
  LexiconScaleDataset dataset,
  String packageSha,
) async {
  if (!p.isAbsolute(source)) {
    throw ArgumentError('Absolute scale input path required');
  }
  if (canonical) {
    final manifest = await LexiconPackageManifestV2.read(source);
    expect(manifest.packageId, packageSha);
    expect(manifest.data['source']['sha256'], dataset.sourceSha256);
    expect(manifest.data['items'], dataset.count);
    expect(manifest.data['entries'], dataset.count);
    for (final payload in manifest.files) {
      final file = File(p.join(source, payload['path'] as String));
      expect(await file.length(), payload['bytes']);
      expect(
        (await sha256.bind(file.openRead()).first).toString(),
        payload['sha256'],
      );
    }
  } else {
    expect(
      (await sha256.bind(File(source).openRead()).first).toString(),
      dataset.sourceSha256,
    );
  }
}

Future<void> installScaleBook(
  AppDatabaseService database,
  LexiconRuntimeSession? runtime,
  String source,
  LexiconReal50kMetrics metrics,
  LexiconScaleDataset dataset,
  String packageSha,
) async {
  await metrics.measure('importWordbook', () async {
    if (runtime != null) {
      await runtime.catalog.installNewBook(
        source,
        name: dataset.bookName,
        glossLanguage: 'zh',
        expectedPackageId: packageSha,
      );
    } else {
      await database.importWordbookFileAsync(
        filePath: source,
        name: dataset.bookName,
      );
    }
  });
  configureLexiconProfile(database);
}

void configureLexiconProfile(AppDatabaseService database) {
  final settings = SettingsService(database);
  settings.saveUiLanguage('en');
  settings.saveStartupPage(AppHomeTab.practice);
  settings.saveFirstRunSetupCompleted(true);
  settings.saveStartupTodoPromptEnabled(false);
  settings.saveRemoteResourcePrewarmCompleted(true);
  settings.saveWeatherEnabled(false);
  settings.savePracticeDashboard(
    const PracticeDashboardState(
      sessionPrefs: PracticeSessionPreferences(showAnswerFeedbackDialog: false),
    ),
  );
}

Future<Map<String, Object>> captureScaleBackup(
  PracticeProcessSandbox sandbox,
  AppState state,
  AppDatabaseService database,
  bool canonical, {
  int expectedPackages = 1,
}) async {
  final root = sandbox.root.path;
  final databasePath = database.dbPath;
  final liveDatabaseFiles = <String, int>{
    for (final suffix in ['', '-wal', '-shm'])
      'database$suffix': await _fileLength(File('$databasePath$suffix')),
  };
  final String backupDatabase;
  final List<File> files;
  if (canonical) {
    final output = await Directory(p.join(root, 'profile-backups')).create();
    expect(p.isWithin(root, await output.resolveSymbolicLinks()), isTrue);
    final backup = await state.backupLexiconApplication(output.path);
    expect(backup.packageCount, expectedPackages);
    backupDatabase = backup.databasePath;
    files = await Directory(backup.directory)
        .list(recursive: true, followLinks: false)
        .where((e) => e is File)
        .cast<File>()
        .toList();
  } else {
    backupDatabase = await database.createSafetyBackup(reason: 'scale_profile');
    files = [File(backupDatabase)];
  }
  final sizes = <String, int>{};
  for (final file in files) {
    expect(p.isWithin(root, await file.resolveSymbolicLinks()), isTrue);
    sizes[p.relative(file.path, from: root)] = await file.length();
  }
  final relativeDatabase = p.relative(backupDatabase, from: root);
  expect(sizes[relativeDatabase], greaterThan(0));
  return {
    'database': relativeDatabase,
    'liveDatabaseFiles': liveDatabaseFiles,
    'fileBytes': sizes,
    'bytes': sizes.values.fold<int>(0, (total, bytes) => total + bytes),
  };
}

Future<int> _fileLength(File file) async =>
    await file.exists() ? file.length() : 0;

AppDependencies real50kDependencies(
  AppDatabaseService database,
  LexiconRuntimeSession? runtime, {
  LexiconLocalDirectoryV2? offlineDirectory,
}) {
  AppDependencies? app;
  return app = AppDependencies.create(
    database: database,
    wordbookRepositoryBuilder: runtime == null
        ? null
        : (_) => LexiconWordbookRepositoryV2(
            runtime.catalog,
            runtimeSelection: runtime.runtimeSelection,
            offlineDirectory: offlineDirectory,
            presentation: () {
              final language = app?.appState.uiLanguage ?? 'en';
              return LexiconPresentationV2(
                revision: language,
                fieldLabel: (key) => localizedFieldLabel(
                  AppI18n(language),
                  WordFieldItem(key: key, label: key, value: ''),
                ),
              );
            },
          ),
  );
}

Future<AppState> mountLexiconProfileApp(
  WidgetTester tester,
  AppDependencies app,
) async {
  await tester.pumpWidget(
    VocabularySleepBootstrap(
      catalogLoader: () => AppI18nCatalog.loadFromAssets(),
      applicationBuilder: () => ProviderScope(
        overrides: app.riverpodOverrides,
        child: app.wrapWithProviders(const VocabularySleepApp()),
      ),
    ),
  );
  final shell = find.byType(AppShell);
  await profileUntil(
    tester,
    () => app.appState.initialized && shell.evaluate().isNotEmpty,
  );
  final state = ProviderScope.containerOf(
    tester.element(shell),
  ).read(appStateProvider);
  expect(identical(state, app.appState), isTrue);
  return state;
}

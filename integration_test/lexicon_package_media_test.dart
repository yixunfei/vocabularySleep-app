import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/lexicon_book_update_page.dart';
import 'package:vocabulary_sleep_app/src/ui/pages/word_detail_page.dart';

import 'support/learning_page_profile_support.dart';
import 'support/lexicon_real50k_application.dart';
import 'support/lexicon_runtime_session.dart';
import 'support/practice_process_sandbox.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  WidgetController.hitTestWarningShouldBeFatal = true;
  testWidgets(
    'Installed package renders PNG and plays PCM audio offline',
    _accept,
  );
}

Future<void> _accept(WidgetTester tester) async {
  final sandbox = PracticeProcessSandbox.open();
  final phase = practiceProcessSetting('PRACTICE_PROCESS_TEST_PHASE');
  expect(phase, isIn(['install', 'android-picker', 'reopen']));
  final picker = phase == 'android-picker';
  final install = phase != 'reopen';
  final source = picker
      ? const String.fromEnvironment('LEXICON_MEDIA_BASELINE')
      : Platform.environment['LEXICON_MEDIA_FIXTURE'] ??
            const String.fromEnvironment('LEXICON_MEDIA_FIXTURE');
  expect(await File(sandbox.databasePath).exists(), !install);
  final paths = PathProviderPlatform.instance;
  final secrets = FlutterSecureStoragePlatform.instance;
  final network = HttpOverrides.current;
  PathProviderPlatform.instance = sandbox;
  FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
  HttpOverrides.global = ProfileOfflineHttp();
  LexiconRuntimeSession? runtime;
  AppDependencies? app;
  try {
    runtime = await LexiconRuntimeSession.open(
      sandbox.root.path,
      packagePath: install ? source : null,
    );
    if (install) configureLexiconProfile(runtime.database);
    app = real50kDependencies(runtime.database, runtime);
    final state = await mountLexiconProfileApp(tester, app);
    final installed = runtime.catalog.installedBookVersions().values.single;
    await state.selectWordbook(
      state.wordbooks.singleWhere((book) => book.id == installed.wordbookId),
    );
    await state.loadSelectedWordbook();
    final summary = state.words.single;
    final shell = tester.element(find.byType(AppShell));
    if (picker) {
      await _applyFromAndroidPicker(
        tester,
        sandbox,
        shell,
        installed.wordbookId,
      );
    }
    Navigator.of(shell).push<void>(
      MaterialPageRoute(builder: (_) => WordDetailPage(initialWord: summary)),
    );
    await tester.pumpAndSettle();
    final open = find.byKey(const ValueKey('lexicon-package-media-open'));
    await profileUntil(tester, () => open.evaluate().isNotEmpty);
    await tester.ensureVisible(open);
    await tester.pumpAndSettle();
    await profileUntil(tester, () => open.hitTestable().evaluate().isNotEmpty);
    await tester.tap(open.hitTestable());
    await tester.pumpAndSettle();
    final image = find.descendant(
      of: find.byKey(const ValueKey('lexicon-package-media-image')),
      matching: find.byType(RawImage),
    );
    await profileUntil(
      tester,
      () =>
          image.evaluate().isNotEmpty &&
          tester.widget<RawImage>(image).image != null,
    );
    final first = tester.widget<RawImage>(image).image!;
    expect(first.width, greaterThan(0));
    expect(first.height, greaterThan(0));
    final play = find.byKey(const ValueKey('lexicon-package-media-play'));
    final stop = find.byKey(const ValueKey('lexicon-package-media-stop'));
    await tester.ensureVisible(play);
    final playback = Stopwatch()..start();
    await tester.tap(play.hitTestable());
    await profileUntil(
      tester,
      () =>
          stop.evaluate().isNotEmpty &&
          tester.widget<IconButton>(stop).onPressed != null,
    );
    await profileUntil(tester, () => play.evaluate().isNotEmpty);
    expect(playback.elapsed, greaterThan(const Duration(seconds: 2)));
    expect(
      find.text(
        AppI18n(state.uiLanguage).t('lexicon.package_media.unavailable'),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    final out = File(p.join(sandbox.root.path, 'package-media-$phase.json'));
    await out.create(exclusive: true);
    await out.writeAsString(
      jsonEncode({
        'phase': phase,
        'pid': pid,
        'platform': Platform.operatingSystem,
        'packageId': runtime.catalog
            .installedBookVersions()
            .values
            .single
            .packageId,
        'wordId': summary.id,
        'studyId': summary.entryUid,
        'decodedImage': [first.width, first.height],
        'audioCompleted': true,
        'elapsedMs': playback.elapsedMilliseconds,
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

Future<void> _applyFromAndroidPicker(
  WidgetTester tester,
  PracticeProcessSandbox sandbox,
  BuildContext shell,
  int wordbookId,
) async {
  expect(Platform.isAndroid, isTrue);
  Navigator.of(shell).push<void>(
    MaterialPageRoute(
      builder: (_) => LexiconBookUpdatePage(wordbookId: wordbookId),
    ),
  );
  await tester.pumpAndSettle();
  final choose = find.byKey(const ValueKey('lexicon-update-choose'));
  await tester.tap(choose.hitTestable());
  await File(
    p.join(sandbox.root.path, 'media-picker-ready.json'),
  ).writeAsString(jsonEncode({'pid': pid}), flush: true);
  final loading = find.byKey(const ValueKey('lexicon-update-loading'));
  final apply = find.byKey(const ValueKey('lexicon-update-apply'));
  await profileUntil(
    tester,
    () => loading.evaluate().isEmpty && apply.evaluate().isNotEmpty,
    timeout: const Duration(minutes: 2),
  );
  final preview = File(p.join(sandbox.root.path, 'media-picker-preview.json'));
  await preview.writeAsString(jsonEncode({'pid': pid}), flush: true);
  final removed = File(
    p.join(sandbox.root.path, 'media-picker-source-removed'),
  );
  await profileUntil(tester, removed.existsSync);
  await tester.tap(apply.hitTestable());
  final done = find.byKey(const ValueKey('lexicon-update-done'));
  await profileUntil(tester, () => done.evaluate().isNotEmpty);
  await tester.tap(done.hitTestable());
  await tester.pumpAndSettle();
}

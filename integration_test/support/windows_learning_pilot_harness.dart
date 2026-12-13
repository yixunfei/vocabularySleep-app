import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';
import 'package:vocabulary_sleep_app/src/repositories/lexicon_wordbook_repository_v2.dart';
import 'package:vocabulary_sleep_app/src/services/database_service.dart';

import 'lexicon_runtime_session.dart';
import 'practice_process_sandbox.dart';

class WindowsLearningPilotHarness {
  WindowsLearningPilotHarness._(this._parent);

  final PracticeProcessSandbox _parent;

  static Future<WindowsLearningPilotHarness> open() async {
    final parent = PracticeProcessSandbox.open();
    HttpOverrides.global = OfflineProcessHttpOverrides();
    dotenv.testLoad();
    await AppI18nCatalog.loadFromAssets();
    return WindowsLearningPilotHarness._(parent);
  }

  Future<void> run(
    WidgetTester tester,
    String caseId,
    Future<void> Function(AppDependencies, String databasePath) verify, {
    bool canonicalLexicon = false,
  }) async {
    final path = p.join(_parent.root.path, 'case-$caseId');
    if (Directory(path).existsSync()) {
      throw StateError('Use a fresh marked test root.');
    }
    Directory(path).createSync();
    File(p.join(path, '.practice-process-test')).createSync(exclusive: true);
    final sandbox = PracticeProcessSandbox.openAt(_parent.root.path, path);
    PathProviderPlatform.instance = sandbox;
    FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
    await sandbox.getApplicationSupportPath();
    final runtime = canonicalLexicon
        ? await LexiconRuntimeSession.open(sandbox.root.path)
        : null;
    final database =
        runtime?.database ??
        await AppDatabaseService.createIsolated(sandbox.databasePath);
    final app = AppDependencies.create(
      database: database,
      wordbookRepositoryBuilder: runtime == null
          ? null
          : (_) => LexiconWordbookRepositoryV2(
              runtime.catalog,
              presentation: () => const LexiconPresentationV2(
                revision: 'en',
                fieldLabel: _label,
              ),
            ),
    );
    try {
      await verify(app, database.dbPath);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await app.appState.closePracticePersistence();
      app.appState.dispose();
      app.aiAssistantGateway.dispose();
      await runtime?.close();
    }
  }

  static void isolateAudioChannels() {
    // Interactions mount multiple application states in one Flutter engine.
    // Standalone pilot executables exercise their native audio lifecycle.
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    Future<void> ignore(MethodCall _) async {}
    messenger.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers'),
      (call) async {
        if (call.method == 'create') {
          final id = call.arguments['playerId'] as String;
          messenger.setMockMethodCallHandler(
            MethodChannel('xyz.luan/audioplayers/events/$id'),
            ignore,
          );
        }
        return null;
      },
    );
    for (final name in [
      'xyz.luan/audioplayers.global',
      'xyz.luan/audioplayers.global/events',
      'flutter_tts',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(name), ignore);
    }
  }

  static String _label(String key) => key;
}

Future<void> tapPilotControl(WidgetTester tester, Finder target) async {
  await Scrollable.ensureVisible(tester.element(target), alignment: .4);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

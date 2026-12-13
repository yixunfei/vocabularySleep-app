import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:vocabulary_sleep_app/src/app/app_bootstrap.dart';
import 'package:vocabulary_sleep_app/src/app/app_dependencies.dart';
import 'package:vocabulary_sleep_app/src/app/app_root.dart';
import 'package:vocabulary_sleep_app/src/i18n/app_i18n_catalog.dart';

import '../integration_test/support/practice_process_sandbox.dart';
import 'learning_pilot_preparation.dart';

PracticeProcessSandbox openOfflineLearningPilot() {
  if (!Platform.isWindows) {
    throw UnsupportedError('This learning pilot entry targets Windows.');
  }
  final sandbox = PracticeProcessSandbox.open();
  PathProviderPlatform.instance = sandbox;
  FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
  HttpOverrides.global = OfflineProcessHttpOverrides();
  return sandbox;
}

void runLearningPilot(
  PracticeProcessSandbox sandbox, {
  required Object caseId,
  required Future<LearningPilotStart> Function(AppDependencies) prepare,
}) {
  for (final suffix in ['', '-wal', '-shm', '-journal']) {
    if (File('${sandbox.databasePath}$suffix').existsSync()) {
      throw StateError('Use a fresh marked directory for each pilot task.');
    }
  }
  File(p.join(sandbox.root.path, '.learning-pilot-case'))
    ..createSync(exclusive: true)
    ..writeAsStringSync('$caseId\n', flush: true);

  late final AppDependencies dependencies;
  late final LearningPilotStart start;
  Future<void> loadCase() async {
    await AppI18nCatalog.loadFromAssets();
    dependencies = AppDependencies.create();
    start = await prepare(dependencies);
  }

  Future<void>? preparation;
  runVocabularySleepApp(
    beforeRunApp: () async => dotenv.testLoad(),
    catalogLoader: () => preparation ??= loadCase(),
    applicationBuilder: () => ProviderScope(
      overrides: dependencies.riverpodOverrides,
      child: dependencies.wrapWithProviders(
        _PilotCaseEntry(caseId: caseId, sandbox: sandbox, start: start),
      ),
    ),
  );
}

class _PilotCaseEntry extends StatefulWidget {
  const _PilotCaseEntry({
    required this.caseId,
    required this.sandbox,
    required this.start,
  });

  final Object caseId;
  final PracticeProcessSandbox sandbox;
  final LearningPilotStart start;

  @override
  State<_PilotCaseEntry> createState() => _PilotCaseEntryState();
}

class _PilotCaseEntryState extends State<_PilotCaseEntry> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final navigator = _findNavigator(context as Element);
      if (navigator == null) {
        throw StateError('The application navigator did not mount.');
      }
      final route = MaterialPageRoute<void>(builder: (_) => widget.start.page);
      unawaited(navigator.push(route));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && route.isCurrent) _recordStart();
      });
    });
  }

  void _recordStart() {
    final start = widget.start;
    final path = p.join(widget.sandbox.root.path, 'learning-pilot-start.json');
    File('$path.tmp').writeAsStringSync(
      jsonEncode({
        'case': widget.caseId,
        'page': start.page.runtimeType.toString(),
        'session': start.sessionId,
        'words': [
          for (final word in start.words)
            {'word': word.word, 'id': word.id, 'wordbookId': word.wordbookId},
        ],
      }),
      flush: true,
    );
    File('$path.tmp').renameSync(path);
  }

  @override
  Widget build(BuildContext context) => const VocabularySleepApp();
}

NavigatorState? _findNavigator(Element element) {
  if (element is StatefulElement && element.state is NavigatorState) {
    return element.state as NavigatorState;
  }
  NavigatorState? found;
  element.visitChildElements((child) => found ??= _findNavigator(child));
  return found;
}

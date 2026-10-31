// Standalone debug app used only by the isolated two-process ownership test.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:vocabulary_sleep_app/main_native.dart' as application;
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';

import 'support/practice_process_sandbox.dart';

void main() {
  final sandbox = PracticeProcessSandbox.open();
  PathProviderPlatform.instance = sandbox;
  FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
  HttpOverrides.global = OfflineProcessHttpOverrides();
  application.main();

  var polls = 0;
  Timer.periodic(const Duration(milliseconds: 100), (timer) {
    polls += 1;
    Element? shell;
    void visit(Element element) {
      if (element.widget is AppShell) shell = element;
      if (shell == null) element.visitChildElements(visit);
    }

    final root = WidgetsBinding.instance.rootElement;
    if (root != null) visit(root);
    if (shell != null) {
      final state = ProviderScope.containerOf(shell!).read(appStateProvider);
      if (!state.initializing && (state.initialized || polls >= 10)) {
        timer.cancel();
        unawaited(() async {
          // AppShell may already have displayed and cleared the startup error.
          // Retry the same instance and inspect its result before the next frame.
          if (!state.initialized) await state.init();
          final rejected =
              !state.initialized && (state.error?.contains('locked') ?? false);
          File(p.join(sandbox.root.path, 'contender.json')).writeAsStringSync(
            jsonEncode({
              'pid': pid,
              'rejected': rejected,
              'error': state.error,
            }),
            flush: true,
          );
          exit(rejected ? 0 : 2);
        }());
      }
    }
    if (polls >= 300) {
      timer.cancel();
      exit(3);
    }
  });
}

// Standalone debug app used only by the isolated two-process ownership test.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/main_native.dart' as application;
import 'package:vocabulary_sleep_app/src/state/app_state_provider.dart';
import 'package:vocabulary_sleep_app/src/ui/app_shell.dart';

import 'support/practice_process_sandbox.dart';

void main() {
  final sandbox = PracticeProcessSandbox.open();
  PathProviderPlatform.instance = sandbox;
  FlutterSecureStoragePlatform.instance = EmptyProcessSecureStorage();
  HttpOverrides.global = OfflineProcessHttpOverrides();
  final before = _observeOwnership(sandbox.databasePath);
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
          final marker = p.join(sandbox.root.path, 'contender.json');
          File('$marker.tmp').writeAsStringSync(
            jsonEncode({
              'pid': pid,
              'rejected': rejected,
              'error': state.error,
              'before': before,
              'after': _observeOwnership(sandbox.databasePath),
            }),
            flush: true,
          );
          File('$marker.tmp').renameSync(marker);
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

Map<String, Object?> _observeOwnership(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    return {
      'lease': db
          .select('SELECT owner,writing FROM practice_writer_lease')
          .map((row) => {'owner': row['owner'], 'writing': row['writing']})
          .toList(),
      'sessions': db
          .select('SELECT session_id,cursor FROM practice_sessions')
          .map(
            (row) => {'session_id': row['session_id'], 'cursor': row['cursor']},
          )
          .toList(),
      for (final table in [
        'practice_answer_receipts',
        'word_memory_events',
        'practice_task_outbox',
      ])
        table: db.select('SELECT COUNT(*) AS n FROM $table').single['n'],
    };
  } finally {
    db.dispose();
  }
}

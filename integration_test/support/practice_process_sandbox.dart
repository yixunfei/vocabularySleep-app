import 'dart:io';

import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// Desktop launches inherit environment variables; mobile APKs use explicit
/// compile-time settings. These settings exist only in integration test targets.
String? practiceProcessSetting(String name) {
  const mobileSettings = {
    'PRACTICE_PROCESS_TEST_BASE': String.fromEnvironment(
      'PRACTICE_PROCESS_TEST_BASE',
    ),
    'PRACTICE_PROCESS_TEST_ROOT': String.fromEnvironment(
      'PRACTICE_PROCESS_TEST_ROOT',
    ),
    'PRACTICE_PROCESS_TEST_PHASE': String.fromEnvironment(
      'PRACTICE_PROCESS_TEST_PHASE',
    ),
    'PRACTICE_PROCESS_TEST_QUALITY': String.fromEnvironment(
      'PRACTICE_PROCESS_TEST_QUALITY',
    ),
    'PRACTICE_PROCESS_TEST_WORKFLOW': String.fromEnvironment(
      'PRACTICE_PROCESS_TEST_WORKFLOW',
    ),
    'PRACTICE_PROCESS_TEST_HISTORICAL_SCHEMA': String.fromEnvironment(
      'PRACTICE_PROCESS_TEST_HISTORICAL_SCHEMA',
    ),
    'PRACTICE_PROCESS_TEST_SCENARIO': String.fromEnvironment(
      'PRACTICE_PROCESS_TEST_SCENARIO',
    ),
    'PRACTICE_PROCESS_TEST_BREAK': String.fromEnvironment(
      'PRACTICE_PROCESS_TEST_BREAK',
    ),
  };
  final value = Platform.environment[name] ?? mobileSettings[name];
  return value == null || value.isEmpty ? null : value;
}

/// This adapter is only compiled into the explicitly launched test target.
class PracticeProcessSandbox extends PathProviderPlatform {
  PracticeProcessSandbox._(this.root);

  final Directory root;
  String get databasePath => p.join(root.path, 'support', 'vocabulary.db');

  static PracticeProcessSandbox open() {
    final base = practiceProcessSetting('PRACTICE_PROCESS_TEST_BASE');
    final requested = practiceProcessSetting('PRACTICE_PROCESS_TEST_ROOT');
    if (base == null || requested == null) {
      throw StateError('An absolute test base and test root are required');
    }
    return PracticeProcessSandbox.openAt(base, requested);
  }

  static PracticeProcessSandbox openAt(String base, String requested) {
    if (!p.isAbsolute(base) || !p.isAbsolute(requested)) {
      throw StateError('An absolute test base and test root are required');
    }
    final resolvedBase = Directory(base).resolveSymbolicLinksSync();
    final resolvedRoot = Directory(requested).resolveSymbolicLinksSync();
    if (!p.isWithin(resolvedBase, resolvedRoot) ||
        !File(p.join(resolvedRoot, '.practice-process-test')).existsSync()) {
      throw StateError('Test root must be a marked child of the test base');
    }
    return PracticeProcessSandbox._(Directory(resolvedRoot));
  }

  Future<String> _directory(String name) async {
    final directory = Directory(p.join(root.path, name));
    await directory.create(recursive: true);
    return directory.path;
  }

  @override
  Future<String?> getApplicationSupportPath() => _directory('support');
  @override
  Future<String?> getApplicationDocumentsPath() => _directory('documents');
  @override
  Future<String?> getApplicationCachePath() => _directory('cache');
  @override
  Future<String?> getTemporaryPath() => _directory('temp');
  @override
  Future<String?> getDownloadsPath() => _directory('downloads');
}

/// Never read or write the user's OS credentials during an isolated test run.
class EmptyProcessSecureStorage extends FlutterSecureStoragePlatform {
  final Map<String, String> _values = {};
  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async => _values[key];
  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {
    _values[key] = value;
  }

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) async => _values.containsKey(key);
  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) async {
    _values.remove(key);
  }

  @override
  Future<void> deleteAll({required Map<String, String> options}) async =>
      _values.clear();
  @override
  Future<Map<String, String>> readAll({
    required Map<String, String> options,
  }) async => Map.of(_values);
}

class OfflineProcessHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionFactory = (uri, proxyHost, proxyPort) => Future.error(
      const SocketException('Isolated integration test is offline'),
    );
    return client;
  }
}

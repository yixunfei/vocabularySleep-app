import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'practice_process_sandbox.dart';

/// A prebuilt device probe only reads instructions from its own QA package.
class LexiconAndroidAcceptanceControl {
  LexiconAndroidAcceptanceControl._(
    this.sandbox,
    this.runId,
    this.phase,
    this.packageSha256,
  );

  static const _appSupport =
      '/data/user/0/group.zn.xianyushengxi.lexiconacceptance/files';
  static const supportedPhases = {'prepare', 'verify', 'verify_again'};

  final PracticeProcessSandbox sandbox;
  final String runId;
  final String phase;
  final String packageSha256;

  String get package =>
      phase == 'prepare' ? p.join(sandbox.root.path, 'package') : '';

  Map<String, Object?> get receipt => {
    'runId': runId,
    'phase': phase,
    'packageSha256': packageSha256,
  };

  static Future<LexiconAndroidAcceptanceControl?> read() async {
    if (!const bool.fromEnvironment('LEXICON_ANDROID_ACCEPTANCE_CONTROL')) {
      return null;
    }
    if (!Platform.isAndroid) throw StateError('Expected an Android probe');
    final support = await PathProviderPlatform.instance
        .getApplicationSupportPath();
    if (support == null ||
        !p.equals(
          await Directory(support).resolveSymbolicLinks(),
          await Directory(_appSupport).resolveSymbolicLinks(),
        )) {
      throw StateError('Expected the dedicated Android acceptance package');
    }
    final base = p.join(_appSupport, 'lexicon-runtime');
    final file = File(p.join(base, 'active-restore-run.json'));
    if (await file.length() > 1024) {
      throw const FormatException('Oversized control');
    }
    final data = jsonDecode(await file.readAsString());
    if (data is! Map ||
        data.length != 3 ||
        data['runId'] is! String ||
        !RegExp(r'^[a-z0-9]{1,24}$').hasMatch(data['runId'] as String) ||
        !supportedPhases.contains(data['phase']) ||
        data['packageSha256'] is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(data['packageSha256'] as String)) {
      throw const FormatException('Invalid Android restore control');
    }
    final runId = data['runId'] as String;
    final sandbox = PracticeProcessSandbox.openAt(base, p.join(base, runId));
    final control = LexiconAndroidAcceptanceControl._(
      sandbox,
      runId,
      data['phase'] as String,
      data['packageSha256'] as String,
    );
    final manifest = File(
      p.join(sandbox.root.path, 'package', 'manifest.json'),
    );
    if (!(await manifest.exists()) ||
        (await sha256.bind(manifest.openRead()).first).toString() !=
            control.packageSha256) {
      throw StateError('The fixture package manifest changed');
    }
    return control;
  }
}

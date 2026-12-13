import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import 'database_application_schema.dart';
import 'isolated_application_schema.dart';
import 'lexicon_application_checkpoint_v2.dart';
import 'lexicon_shadow_audit_v2.dart';

part 'lexicon_historical_application_schema_v2.dart';

const _historicalFormat = 'lexicon.historical-application-copy.v1';
const _historicalManifestLimit = 4 * 1024 * 1024;

class LexiconHistoricalApplicationV2 {
  const LexiconHistoricalApplicationV2(this.directory, this.sourceVersion);

  final String directory;
  final int sourceVersion;
  String get originalPath => p.join(directory, 'original.sqlite');
  String get databasePath => p.join(directory, 'application.sqlite');
}

Future<LexiconHistoricalApplicationV2> prepareLexiconHistoricalApplicationV2({
  required String rehearsalRoot,
  required String sourcePath,
  required String outputRoot,
}) => Isolate.run(
  () => prepareLexiconHistoricalApplicationInWorkerV2(
    rehearsalRoot: rehearsalRoot,
    sourcePath: sourcePath,
    outputRoot: outputRoot,
  ),
);

/// Copy-only import for supported historical schema profiles. Normal app
/// startup and the existing shadow preparation still require the current schema.
Future<LexiconHistoricalApplicationV2>
prepareLexiconHistoricalApplicationInWorkerV2({
  required String rehearsalRoot,
  required String sourcePath,
  required String outputRoot,
  Future<void> Function()? beforePublish,
}) async {
  final root = await _historicalRoot(rehearsalRoot);
  final output = await _historicalDirectory(root, outputRoot);
  final path = await requireLexiconCheckpointFileV2(sourcePath);
  if (!p.isWithin(root, path)) {
    throw StateError('Historical application escapes rehearsal');
  }
  final source = await LexiconApplicationCheckpointV2.openHistorical(path);
  try {
    final version = source.audit['user_version'] as int;
    final reference = sqlite3.openInMemory();
    try {
      createApplicationSchema(reference);
      _verifyHistoricalSchema(source.db, reference, version);
      final token = const Uuid().v4();
      final staging = await Directory(output).createTemp('.legacy-$token-');
      final candidate = LexiconHistoricalApplicationV2(staging.path, version);
      await File(path).copy(candidate.originalPath);
      await verifyLexiconCheckpointFileV2(
        candidate.originalPath,
        source.evidence,
      );
      await File(candidate.originalPath).copy(candidate.databasePath);
      final after = _upgradeHistoricalCopy(
        candidate.databasePath,
        source,
        reference,
      );
      final files = {
        'original': source.evidence,
        'application': await lexiconCheckpointEvidenceV2(
          candidate.databasePath,
        ),
      };
      await beforePublish?.call();
      await source.verify();
      await verifyLexiconCheckpointFileV2(
        candidate.originalPath,
        files['original']!,
      );
      await verifyLexiconCheckpointFileV2(
        candidate.databasePath,
        files['application']!,
      );
      final encoded = utf8.encode(
        jsonEncode({
          'format': _historicalFormat,
          'source': path,
          'release': _historicalRelease(version),
          'before': source.audit,
          'after': after,
          'files': files,
          'switch_allowed': false,
          'redistribution_allowed': false,
        }),
      );
      if (encoded.length > _historicalManifestLimit) {
        throw StateError('Historical copy manifest limit');
      }
      await File(
        p.join(staging.path, 'historical.json'),
      ).writeAsBytes(encoded, flush: true);
      final published = await staging.rename(p.join(output, 'h-$token'));
      return LexiconHistoricalApplicationV2(published.path, version);
    } finally {
      reference.dispose();
    }
  } finally {
    source.close();
  }
}

Future<LexiconHistoricalApplicationV2> verifyLexiconHistoricalApplicationV2({
  required String rehearsalRoot,
  required String directory,
}) => Isolate.run(() => _verifyHistoricalCopy(rehearsalRoot, directory));

Future<LexiconHistoricalApplicationV2> _verifyHistoricalCopy(
  String rehearsalRoot,
  String directory,
) async {
  final root = await _historicalRoot(rehearsalRoot);
  final path = await _historicalDirectory(root, directory);
  final name = p.basename(path);
  if (!name.startsWith('h-') ||
      !Uuid.isValidUUID(fromString: name.substring(2))) {
    throw StateError('Historical copy is not published');
  }
  final manifest = File(
    await requireLexiconCheckpointFileV2(p.join(path, 'historical.json')),
  );
  if (await manifest.length() > _historicalManifestLimit) {
    throw StateError('Historical copy manifest limit');
  }
  final bytes = await manifest.readAsBytes();
  if (bytes.length > _historicalManifestLimit) {
    throw StateError('Historical copy manifest limit');
  }
  final record = jsonDecode(utf8.decode(bytes)) as Map;
  final before = record['before'] as Map;
  final version = before['user_version'] as int;
  if (record['format'] != _historicalFormat ||
      record['release'] != _historicalRelease(version) ||
      record['switch_allowed'] != false ||
      record['redistribution_allowed'] != false) {
    throw StateError('Unsupported historical copy manifest');
  }
  final result = LexiconHistoricalApplicationV2(path, version);
  final original = await LexiconApplicationCheckpointV2.openHistorical(
    result.originalPath,
  );
  try {
    final application = await LexiconApplicationCheckpointV2.open(
      result.databasePath,
    );
    try {
      final files = record['files'] as Map;
      if (jsonEncode(original.evidence) != jsonEncode(files['original']) ||
          jsonEncode(application.evidence) !=
              jsonEncode(files['application']) ||
          jsonEncode(original.audit) != jsonEncode(before) ||
          jsonEncode(application.audit) != jsonEncode(record['after'])) {
        throw StateError('Historical checkpoint evidence changed');
      }
      final reference = sqlite3.openInMemory();
      try {
        createApplicationSchema(reference);
        _verifyHistoricalSchema(original.db, reference, version);
        _verifyUpgradeConservation(
          original,
          application.db,
          reference,
          version,
        );
      } finally {
        reference.dispose();
      }
      await original.verify();
      await application.verify();
    } finally {
      application.close();
    }
  } finally {
    original.close();
  }
  return result;
}

Future<String> _historicalRoot(String rehearsalRoot) async {
  final root = await Directory(rehearsalRoot).resolveSymbolicLinks();
  await requireLexiconCheckpointFileV2(p.join(root, '.practice-process-test'));
  return root;
}

Future<String> _historicalDirectory(String root, String path) async {
  final resolved = await Directory(path).resolveSymbolicLinks();
  if (!p.isWithin(root, resolved) ||
      !p.equals(resolved, p.normalize(p.absolute(path)))) {
    throw StateError('Historical output escapes rehearsal');
  }
  return resolved;
}

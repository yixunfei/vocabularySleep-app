part of 'lexicon_shadow_preparation_v2.dart';

Future<String> _regularShadowFile(String path) async {
  final file = File(path).absolute;
  if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file ||
      !p.equals(file.path, await file.resolveSymbolicLinks())) {
    throw StateError(
      'Shadow preparation requires a regular file without links',
    );
  }
  return file.path;
}

void _probeShadowSource(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    assertIsolatedApplicationConnection(db);
  } finally {
    db.dispose();
  }
}

Map<String, Object?> _auditShadowPath(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    db.execute('BEGIN');
    return auditLexiconShadowInputV2(db);
  } finally {
    db.dispose();
  }
}

void _requireShadowFingerprint(Map input, Map actual) {
  // Compare the whole report too: editing a manifest's counts must not pass
  // merely because its stored fingerprint string was left unchanged.
  if (jsonEncode(input) != jsonEncode(actual)) {
    throw StateError('Shadow input changed or copy failed exact verification');
  }
}

Future<Map<String, Object?>> _shadowFileEvidence(String path) async => {
  'bytes': await File(path).length(),
  'sha256': (await sha256.bind(File(path).openRead()).first).toString(),
};

Future<void> _verifyShadowFileEvidence(String path, Map evidence) async {
  for (final suffix in ['-wal', '-shm', '-journal']) {
    if (await FileSystemEntity.type('$path$suffix', followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError('Prepared shadow has live journal sidecars');
    }
  }
  final actual = await _shadowFileEvidence(path);
  if (evidence['bytes'] != actual['bytes'] ||
      evidence['sha256'] != actual['sha256']) {
    throw StateError('Prepared shadow file changed');
  }
}

LexiconShadowPreparationV2 _shadowResult(
  String directory,
  String source,
  Map input,
) {
  final tables = input['tables'] as Map;
  return LexiconShadowPreparationV2(
    directory: directory,
    sourcePath: source,
    sourceFingerprint: input['fingerprint'] as String,
    tableCount: tables.length,
    wordCount: (tables['words'] as Map)['rows'] as int,
  );
}

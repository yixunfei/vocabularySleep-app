import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:vocabulary_sleep_app/src/models/reading_draft.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/models/reading_progress.dart';
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/services/built_in_wordbook_source.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/wordbook_import_service.dart';

import 'support/practice_process_sandbox.dart';

const _setting = 'reading-restore-stage';
const _localId = 'd57383dd-dcc4-42b2-a977-aeb5f679ff2d';
const _incomingId = '6206cb3f-da98-4db1-b3a7-2d7704d24714';
const _target = StudySenseSnapshot(
  wordbookId: 17,
  identity: 'restore:platform',
  senseIndex: 0,
  word: 'platform',
  meaning: 'a place to board a train',
  language: 'en',
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'ordinary restore keeps local reading after process kill',
    (tester) async {
      if (!Platform.isAndroid || !kProfileMode) {
        throw StateError('Use an isolated Android Profile build');
      }
      final sandbox = PracticeProcessSandbox.open();
      final root = sandbox.root.path;
      final phase = File(
        p.join(root, 'reading-phase'),
      ).readAsStringSync().trim();
      expect(phase, isIn(['interrupt', 'recover', 'reopen']));
      final previous = PathProviderPlatform.instance;
      PathProviderPlatform.instance = sandbox;
      final source = _ControlledCatalog();
      final db = AppDatabaseService(
        WordbookImportService(),
        builtInWordbookSource: source,
      );
      try {
        await db.init();
        final marker = File('${db.dbPath}.restore_pending');
        if (phase == 'interrupt') {
          await _interrupt(db, source, root, marker);
        } else if (phase == 'recover') {
          expect(marker.existsSync(), isFalse);
          final previous = _read(root, 'interrupt');
          expect(pid, isNot(previous['pid']));
          _check(db, previous, restored: false);
          _report(root, 'recover', {'draftId': previous['draftId']});
          await db.restoreSafetyBackup(previous['backup'] as String);
          expect(marker.existsSync(), isFalse);
          _check(db, previous, restored: true);
          _report(root, 'commit', {'draftId': previous['draftId']});
        } else {
          expect(marker.existsSync(), isFalse);
          expect(pid, isNot(_read(root, 'commit')['pid']));
          _check(db, _read(root, 'interrupt'), restored: true);
          _report(root, 'reopen', {
            'draftId': _read(root, 'commit')['draftId'],
          });
        }
      } finally {
        db.dispose();
        PathProviderPlatform.instance = previous;
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

Future<void> _interrupt(
  AppDatabaseService db,
  _ControlledCatalog source,
  String root,
  File marker,
) async {
  final library = db.readingLibrary;
  final incoming = _passage(_incomingId, 'Incoming station notice');
  library.save(incoming);
  db.setSetting(_setting, 'backup');
  final backup = await db.createSafetyBackup(reason: 'restore_crash');
  library.delete(incoming.id, expectedDigest: incoming.digest);
  library.save(
    _passage(_localId, 'Local station notice'),
    progress: ReadingProgress(paragraph: 1, unfamiliar: {0}),
  );
  final revision = library.saveDraft(
    ReadingDraft(
      targets: const [_target],
      topic: 'Local working draft',
    ).encode(),
  );
  db.setSetting(_setting, 'local');
  final ready = Completer<void>();
  source.pause = () async {
    expect(marker.existsSync(), isTrue);
    expect(File(db.dbPath).existsSync(), isTrue);
    _report(root, 'interrupt', {'draftId': revision.id, 'backup': backup});
    await ready.future;
  };
  await db.restoreSafetyBackup(backup);
  fail('The controller must terminate the app during the restore');
}

void _check(AppDatabaseService db, Map evidence, {required bool restored}) {
  expect(db.getSetting(_setting), restored ? 'backup' : 'local');
  final library = db.readingLibrary;
  expect(library.list(), hasLength(restored ? 2 : 1));
  expect(
    library.load(_incomingId)?.title,
    restored ? 'Incoming station notice' : null,
  );
  final local = library.load(_localId)!;
  expect(local.progress.paragraph, 1);
  expect(local.progress.unfamiliar, {0});
  final draft = library.loadDraft(id: evidence['draftId'] as String)!;
  expect(ReadingDraft.decode(draft.payload).topic, 'Local working draft');
  expect(draft.version.revision, 1);
}

ReadingMaterial _passage(String id, String title) => ReadingMaterial(
  id: id,
  createdAt: DateTime.utc(2026),
  source: ReadingMaterialSource.template,
  title: title,
  language: 'en',
  genre: ReadingGenre.practical,
  targets: const [_target],
  paragraphs: [
    ReadingParagraph(const [ReadingSpan('Train to the city.')]),
    ReadingParagraph(const [ReadingSpan('platform', target: 0)]),
  ],
);

Map _read(String root, String phase) =>
    jsonDecode(File(p.join(root, '$phase.json')).readAsStringSync()) as Map;

void _report(String root, String phase, Map<String, Object?> data) {
  final output = File(p.join(root, '$phase.json'));
  final staged = File('${output.path}.tmp');
  staged.writeAsStringSync(jsonEncode({'pid': pid, ...data}), flush: true);
  staged.renameSync(output.path);
}

class _ControlledCatalog extends AssetBuiltInWordbookSource {
  Future<void> Function()? pause;

  @override
  Future<List<BuiltInWordbookConfig>> listBuiltInWordbooks() async {
    await pause?.call();
    return const [];
  }
}

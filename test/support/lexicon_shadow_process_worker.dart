import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/models/word_field.dart';
import 'package:vocabulary_sleep_app/src/services/database_service_native.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_catalog_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_shadow_preparation_v2.dart';

import 'lexicon_shadow_process_fixture.dart';

// Explicit target for scripts/run_lexicon_shadow_process.py, not the default suite.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;
  final root = env['LEXICON_SHADOW_PROCESS_ROOT'];
  final phase = env['LEXICON_SHADOW_PROCESS_PHASE'];
  final point = env['LEXICON_SHADOW_PROCESS_POINT'];
  final nonce = env['LEXICON_SHADOW_PROCESS_NONCE'];
  test(
    'isolated shadow adoption process $phase $point',
    () async {
      if (root == null ||
          nonce == null ||
          !RegExp(r'^[a-f0-9]{32}$').hasMatch(nonce)) {
        throw StateError('Use the explicit process controller');
      }
      final allowed = p.join(Directory.current.path, 'build', 'lsp');
      if (!p.isWithin(allowed, root) || !await Directory(root).exists()) {
        throw StateError('Invalid process fixture directory');
      }
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => root);
      final fixtureFile = File(p.join(root, 'fixture.json'));
      if (phase == 'prepare') {
        if (await fixtureFile.exists()) {
          throw StateError('Fixture already exists');
        }
        final fixture = await _createMediaFixture(root);
        fixture['source_sha256'] = await _sha(fixture['source'] as String);
        await fixtureFile.writeAsString(jsonEncode(fixture), flush: true);
        return;
      }
      final fixture = jsonDecode(await fixtureFile.readAsString()) as Map;
      final job = fixture['job'] as String;
      if (!p.isWithin(root, job)) throw StateError('Job outside fixture');
      if (phase == 'interrupt') {
        await _interrupt(job, root, point, nonce);
        return;
      }
      if (phase != 'recover' && phase != 'reopen') {
        throw StateError('Unknown phase');
      }
      await _recover(root, phase!, point, nonce, fixture);
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}

Future<void> _interrupt(
  String job,
  String root,
  String? point,
  String nonce,
) async {
  void stop(String reached) {
    if (point != reached) return;
    final marker = File(p.join(root, 'checkpoint.json'));
    marker.writeAsStringSync(
      jsonEncode({
        'nonce': nonce,
        'point': reached,
        'pid': pid,
        'executable': Platform.resolvedExecutable,
      }),
      flush: true,
    );
    // The controller terminates this OS process while its DB/owner remain
    // live. No Dart exception, finally block or graceful disposal runs.
    while (true) {
      sleep(const Duration(seconds: 1));
    }
  }

  var words = 0;
  await adoptLexiconShadowReferencesV2(
    job,
    batchSize: 1,
    onWord: (_) {
      words++;
      stop('word-$words');
    },
    onBatch: (_, n) async => stop('batch-$n'),
    onBook: (_) async => stop('book'),
  );
  fail('Requested checkpoint was not reached');
}

Future<Map<String, Object?>> _createMediaFixture(String root) async {
  final bytes = <int>[0, 255, 128, 1, 2, 3];
  final media = File(p.join(root, 'original-media'));
  await media.writeAsBytes(bytes);
  final claims = File(p.join(root, 'media-claims.jsonl'));
  final fixture = await createShadowProcessFixture(
    root,
    media: const [
      WordFieldMediaItem(
        type: WordFieldMediaType.audio,
        source: 'legacy/voice.mp3',
      ),
    ],
    mediaClaims: (db) async {
      await claims.writeAsString(
        db
            .select('SELECT id FROM word_field_media ORDER BY id')
            .map(
              (row) =>
                  '${jsonEncode({'media_id': row['id'], 'path': media.path, 'bytes': bytes.length, 'sha256': sha256.convert(bytes).toString()})}\n',
            )
            .join(),
      );
      return claims.path;
    },
  );
  await media.rename('${media.path}.offline');
  await claims.rename('${claims.path}.offline');
  return {...fixture, 'media_bytes': bytes};
}

Future<void> _recover(
  String root,
  String phase,
  String? point,
  String nonce,
  Map fixture,
) async {
  final job = fixture['job'] as String;
  final path = p.join(job, 'application.sqlite');
  final before = _snapshot(path, fixture['book'] as int);
  if (phase == 'recover') {
    final processed = {
      'word-1': 0,
      'word-2': 1,
      'batch-1': 1,
      'batch-2': 2,
      'book': 2,
    }[point];
    expect(before['processed'], processed);
    expect(before['phase'], 'adopting');
    expect(before['active'], point == 'book' ? 1 : 0);
    expect(before['events'], processed! * 2);
    await expectLater(AppDatabaseService.openIsolated(path), throwsStateError);
  } else {
    expect(before['phase'], 'references_ready');
  }
  final visited = <int>[];
  if (phase == 'recover') {
    final ready = await adoptLexiconShadowReferencesV2(
      job,
      batchSize: 1,
      onWord: visited.add,
    );
    expect(ready.phase, 'references_ready');
    // Revalidate the finished migration before application initialization
    // changes runtime schema. Later launches use normal application open.
    await adoptLexiconShadowReferencesV2(
      job,
      onWord: (_) {
        fail('Completed migration must not repeat a word');
      },
    );
  }
  final ids = (fixture['ids'] as List).cast<int>();
  expect(
    visited,
    phase == 'recover'
        ? ids.skip(before['processed'] as int).toList()
        : isEmpty,
  );
  final after = _snapshot(path, fixture['book'] as int);
  expect(after['events'], 4);
  expect(after['active'], 1);
  expect(after['processed'], 2);
  expect(
    (after['event_rows'] as List).take(before['events'] as int).toList(),
    before['event_rows'],
  );
  await _verifyCatalog(path, job, fixture, ids);
  expect(await _sha(fixture['source'] as String), fixture['source_sha256']);
  await File(p.join(root, '$phase.json')).writeAsString(
    jsonEncode({
      'nonce': nonce,
      'point': point,
      'pid': pid,
      'phase': phase,
      'before': before,
      'after': after,
      'visited': visited,
      'identities': fixture['identities'],
      'source_sha256': fixture['source_sha256'],
      'catalog_verified': true,
      'sentinel_verified': true,
      'frozen_media_verified': true,
    }),
    flush: true,
  );
}

Future<void> _verifyCatalog(
  String path,
  String job,
  Map fixture,
  List<int> ids,
) async {
  final app = await AppDatabaseService.openIsolated(path);
  final catalog = await LexiconApplicationCatalogV2.open(
    app,
    p.join(job, 'content'),
  );
  try {
    final words = app.getWordsLite(fixture['book'] as int);
    expect(words.map((w) => w.id), ids);
    for (var i = 0; i < words.length; i++) {
      final word = await catalog.hydrate(words[i], fieldLabel: (key) => key);
      expect(word!.word, 'personal-$i');
      expect(word.displayMeaning, contains('meaning-$i'));
      final media = word.fields
          .singleWhere((field) => field.key == 'meaning')
          .media
          .single;
      expect(p.isWithin(p.join(job, 'content', 'media'), media.source), isTrue);
      expect(await File(media.source).readAsBytes(), fixture['media_bytes']);
    }
    final bindings = app.isolatedConnection.select(
      'SELECT legacy_word_id AS old_word_id,study_id FROM v2_study_items ORDER BY local_id',
    );
    expect(
      bindings.map((r) => Map<String, Object?>.from(r)).toList(),
      fixture['identities'],
    );
    expect(
      app.isolatedConnection
          .select('SELECT hex(value) AS bytes,note FROM process_sentinel')
          .single
          .values
          .toList(),
      ['00FF80', 'keep untouched'],
    );
  } finally {
    await catalog.close();
    app.dispose();
  }
}

Future<String> _sha(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

Map<String, Object?> _snapshot(String path, int book) {
  // Read/write open is required for SQLite hot-journal recovery after OS kill.
  final db = sqlite3.open(path);
  try {
    expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    final events = db.select('SELECT * FROM v2_mutations ORDER BY sequence');
    return {
      'phase': db
          .select('SELECT phase FROM v2_shadow_adoption_meta')
          .single['phase'],
      'processed': db.select(
        'SELECT processed FROM v2_shadow_adoption_books WHERE old_book_id=?',
        [book],
      ).single['processed'],
      'active': db
          .select('SELECT count(*) AS n FROM v2_active_content')
          .single['n'],
      'events': events.length,
      'event_rows': events.map((r) => Map<String, Object?>.from(r)).toList(),
    };
  } finally {
    db.dispose();
  }
}

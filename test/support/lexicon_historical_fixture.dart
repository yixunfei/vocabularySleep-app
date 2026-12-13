import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_application_checkpoint_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_historical_application_v2.dart';

const historicalBookId = 41;
const historicalWordIds = [11, 29];

Future<void> createHistoricalReleaseFixture(
  String path,
  int version, {
  File? schemaFile,
}) async {
  final schema =
      schemaFile ??
      File(
        p.join(
          Directory.current.path,
          'test',
          'fixtures',
          'lexicon_historical',
          'schema-$version.sql',
        ),
      );
  await File(path).create(exclusive: true);
  final db = sqlite3.open(path, mode: OpenMode.readWrite);
  try {
    db.execute('PRAGMA foreign_keys=ON');
    db.execute(await schema.readAsString());
    db.execute('''
      PRAGMA application_id=1234;
      CREATE TABLE lexicon_isolation_meta(
        singleton INTEGER PRIMARY KEY CHECK(singleton=1),version INTEGER NOT NULL
      );
      INSERT INTO lexicon_isolation_meta VALUES (1,1);
      INSERT INTO wordbooks(id,name,path,word_count) VALUES
        (3,'Favorites','builtin:favorites',0),
        (7,'Task','builtin:task',0),
        (41,'process','fixture:process',2);
      INSERT INTO notes(id,title,content,color,sort_order)
        VALUES(17,'historical note','preserve extension data','blue',5);
      INSERT INTO todos(id,content,priority,category,note,sort_order)
        VALUES(23,'historical task',7,'review','preserve scheduling',3);
      INSERT INTO timer_records(id,start_time,duration_minutes)
        VALUES(29,'2026-04-12T23:45:00',27);
      INSERT INTO settings VALUES('historical-setting','historic value');
      CREATE TABLE historical_extra(word_id INTEGER REFERENCES words(id), raw BLOB, description TEXT);
    ''');
    for (var i = 0; i < historicalWordIds.length; i++) {
      final id = historicalWordIds[i];
      final word = 'personal-$i';
      final meaning = 'meaning-$i';
      db.execute(
        '''
        INSERT INTO words(id,wordbook_id,word,meaning,search_word,search_meaning,
          search_details,search_word_compact,search_details_compact,extension_json,entry_json)
        VALUES (?,?,?,?,?,?,?,?,?,?,?)
      ''',
        [
          id,
          historicalBookId,
          word,
          meaning,
          word,
          meaning,
          meaning,
          'personal$i',
          'meaning$i',
          jsonEncode({'testExtension': i}),
          jsonEncode({'word': word, 'meaning': meaning}),
        ],
      );
      db.execute(
        '''
        INSERT INTO word_fields(id,word_id,field_key,field_label,field_value_json,sort_order)
        VALUES(?,?,'meaning','Meaning',?,0)
      ''',
        [id * 10, id, jsonEncode(meaning)],
      );
      if (version == 9) {
        db.execute(
          'UPDATE words SET entry_uid=?,primary_gloss=?,sort_index=? WHERE id=?',
          ['tag-nine-$id', meaning, i, id],
        );
      }
    }
    db.execute('''
      INSERT INTO progress(id,word_id,times_played,times_correct,familiarity)
        VALUES(11,11,4,3,0.75);
      INSERT INTO user_marks(id,word_id,type,note)
        VALUES(2,11,'important','historical note');
      INSERT INTO historical_extra(rowid,word_id,raw,description)
        VALUES(91,29,x'00ff80',CAST(x'fefe' AS TEXT));
      CREATE VIEW historical_extra_ids AS SELECT rowid,word_id FROM historical_extra;
      CREATE INDEX idx_historical_extra_word ON historical_extra(word_id);
      CREATE TRIGGER historical_extra_insert AFTER INSERT ON historical_extra
        BEGIN SELECT new.word_id; END;
      UPDATE sqlite_sequence SET seq=70 WHERE name='words';
    ''');
    if (version == 9) {
      final audio = File(p.join(p.dirname(path), 'tone.wav'));
      await _writeHistoricalAudio(audio);
      db.execute(
        '''
        INSERT INTO downloaded_ambient_sounds(
          id,sound_id,remote_key,relative_path,category_key,name,file_path
        ) VALUES(63,'offline-ambient','fixture','tone.wav','test','tone',?)
      ''',
        [audio.path],
      );
    }
  } finally {
    db.dispose();
  }
}

Future<void> _writeHistoricalAudio(File file) async {
  const samples = 800;
  const dataBytes = samples * 2;
  final wave = Uint8List(44 + dataBytes);
  final header = ByteData.sublistView(wave);
  wave.setRange(0, 4, ascii.encode('RIFF'));
  header.setUint32(4, 36 + dataBytes, Endian.little);
  wave.setRange(8, 16, ascii.encode('WAVEfmt '));
  header
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, 8000, Endian.little)
    ..setUint32(28, 16000, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  wave.setRange(36, 40, ascii.encode('data'));
  header.setUint32(40, dataBytes, Endian.little);
  await file.create(exclusive: true);
  await file.writeAsBytes(wave, flush: true);
}

Future<Map<String, Object?>> upgradeHistoricalFixture(
  String root,
  String workingPath,
  int version, {
  File? schemaFile,
}) async {
  await File(p.join(root, '.practice-process-test')).create(exclusive: true);
  final tagged = p.join(root, 'tagged.sqlite');
  await createHistoricalReleaseFixture(tagged, version, schemaFile: schemaFile);
  final output = await Directory(p.join(root, 'historic')).create();
  final prepared = await prepareLexiconHistoricalApplicationV2(
    rehearsalRoot: root,
    sourcePath: tagged,
    outputRoot: output.path,
  );
  await verifyLexiconHistoricalApplicationV2(
    rehearsalRoot: root,
    directory: prepared.directory,
  );
  await File(prepared.databasePath).copy(workingPath);
  final audio = p.join(root, 'tone.wav');
  return {
    'sourceVersion': version,
    'tagged': tagged,
    'snapshotDirectory': prepared.directory,
    'taggedEvidence': await lexiconCheckpointEvidenceV2(tagged),
    'upgradedEvidence': await lexiconCheckpointEvidenceV2(workingPath),
    if (version == 9)
      'ambient': {'path': audio, ...await lexiconCheckpointEvidenceV2(audio)},
  };
}

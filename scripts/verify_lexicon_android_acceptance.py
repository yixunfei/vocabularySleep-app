"""Verify closed databases from an isolated Android acceptance run."""

import argparse
from contextlib import closing
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import sqlite3
import tarfile
import tempfile


PHASES = ('prepare', 'verify', 'verify_again')
PACKAGE = 'group.zn.xianyushengxi.lexiconacceptance'


def require(condition, message):
  if not condition:
    raise ValueError(message)


def read_json(path):
  return json.loads(path.read_text(encoding='utf-8-sig'))


def sha256(path):
  with path.open('rb') as data:
    return hashlib.file_digest(data, 'sha256').hexdigest()


def open_readonly(path):
  return closing(sqlite3.connect(path.resolve().as_uri() + '?mode=ro&immutable=1', uri=True))


def check_integrity(db, label):
  require(db.execute('PRAGMA integrity_check').fetchall() == [('ok',)], f'{label}: integrity')
  require(not db.execute('PRAGMA foreign_key_check').fetchall(), f'{label}: foreign keys')


def read_fixture(package, manifest_sha):
  manifest_path = package / 'manifest.json'
  require(sha256(manifest_path) == manifest_sha, 'Fixture manifest hash differs')
  manifest = read_json(manifest_path)
  hashes = {'manifest.json': manifest_sha}
  payloads = {'content.sqlite', 'entries-00000.jsonl.gz', 'items-00000.jsonl.gz'}
  require(
    len(manifest['files']) == 3 and {file['path'] for file in manifest['files']} == payloads,
    'Unexpected fixture files',
  )
  for file in manifest['files']:
    path = package / file['path']
    require(path.stat().st_size == file['bytes'], f'{path.name}: length')
    require(sha256(path) == file['sha256'], f'{path.name}: digest')
    hashes[path.name] = file['sha256']
  with open_readonly(package / 'content.sqlite') as db:
    check_integrity(db, 'fixture')
    items = db.execute('''
      SELECT i.book_id,i.item_id,i.entry_id,e.revision,e.lemma
      FROM book_items i JOIN entries e USING(entry_id) ORDER BY i.ordinal
    ''').fetchall()
  require(len(items) == manifest['items'] == 47, 'Expected 47 fixture items')
  return hashes, items


def read_closed_database(archive, member_names, remote, receipt_root, temp_db, cursor, setting):
  relative = PurePosixPath(remote).relative_to(PurePosixPath(receipt_root))
  require(relative.parts and '..' not in relative.parts, f'Unsafe database path: {remote}')
  prefix = PurePosixPath(receipt_root).name
  archive_path = str(PurePosixPath(prefix) / relative)
  member = archive.getmember(archive_path)
  require(member.isfile() and member.size > 0, f'Expected database file: {archive_path}')
  for suffix in ('-journal', '-wal'):
    sidecar = member_names.get(archive_path + suffix)
    require(sidecar is None or (sidecar.isfile() and sidecar.size == 0), f'Live {suffix}: {remote}')
  with archive.extractfile(member) as handle:
    temp_db.write_bytes(handle.read())
  with open_readonly(temp_db) as db:
    check_integrity(db, remote)
    recovery = db.execute("SELECT cursor FROM practice_sessions WHERE session_id='native-restore-process'").fetchall()
    value = db.execute("SELECT value FROM settings WHERE key='nativeRestoreProbe'").fetchall()
    receipts, = db.execute('SELECT count(*) FROM practice_answer_receipts').fetchone()
    events, = db.execute('SELECT count(*) FROM word_memory_events').fetchone()
    bindings = db.execute('''
      SELECT w.id,s.study_id,s.book_id,s.book_item_id,s.entry_id,r.revision,w.word
      FROM words w JOIN v2_study_items s ON s.local_id=w.id
      JOIN v2_app_word_refs r ON r.word_id=w.id AND r.study_id=s.study_id
      ORDER BY w.sort_index,w.id
    ''').fetchall()
  require(recovery == [(cursor,)] and value == [(setting,)], f'{remote}: cursor or setting')
  require(receipts == events == cursor, f'{remote}: receipt count or memory events')
  facts = dict(
    sha256=sha256(temp_db), integrity='ok', foreignKeyErrors=0, cursor=cursor,
    receipts=receipts, memoryEvents=events, setting=setting,
  )
  return facts, bindings


def check_backup_manifest(archive, remote, receipt_root, digest):
  relative = PurePosixPath(remote).relative_to(PurePosixPath(receipt_root))
  require(relative.parts and '..' not in relative.parts, f'Unsafe backup path: {remote}')
  path = PurePosixPath(receipt_root).name / relative / 'manifest.json'
  member = archive.getmember(str(path))
  require(member.isfile(), f'Expected backup manifest: {path}')
  with archive.extractfile(member) as source:
    manifest = json.load(source)
  require(
    manifest['release_allowed'] is False
    and manifest['database']['path'] == 'application.sqlite'
    and manifest['database']['sha256'] == digest,
    f'{path}: backup database digest',
  )


def verify_run(run_dir, package, windows_path):
  run = read_json(run_dir / 'run.json')
  proof = {}
  if run['format'] == 'wordbook.android-acceptance-restore-run.v2':
    boot, digest = run['bootId'], run['installedApkSha256']
    require(re.fullmatch(r'[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}', boot), 'Android boot identity')
    require(re.fullmatch(r'[0-9a-f]{64}', digest)
            and digest == run['apk']['apkSha256']
            and all(stage['installedApkSha256'] == digest for stage in run['phases']), 'Installed APK digest differs')
    proof = dict(bootId=boot, installedApkSha256=digest)
  else:
    require(run['format'] == 'wordbook.android-acceptance-restore-run.v1'
            and run['physicalAndroidDeviceTested'] is False, 'Expected installed APK evidence for a physical run')
  require(run['apk']['applicationId'] == PACKAGE and run['apk']['debuggable'] is True, 'APK scope')
  require(run['releaseAllowed'] is False and run['realUserMigrationAllowed'] is False, 'Authorization changed')
  expected_scope = 'physical_android_preflight' if run['physicalAndroidDeviceTested'] else 'isolated_android_emulator_preflight'
  require(run['apk']['device']['scope'] == expected_scope, 'Device scope differs')
  require(tuple(stage['phase'] for stage in run['phases']) == PHASES, 'Expected three processes')
  require(len({stage['ready']['pid'] for stage in run['phases']}) == 3, 'Repeated process ID')
  hashes, items = read_fixture(package, run['packageSha256'])
  windows = read_json(windows_path)
  require(windows['package']['manifestSha256'] == run['packageSha256'], 'Windows fixture differs')
  require(windows['package']['contentSha256'] == hashes['content.sqlite'], 'Windows content differs')

  initial = run['phases'][0]
  prepared = initial['restore']
  root = run['receiptRoot']
  base = f"/{PACKAGE}/files/lexicon-runtime/{run['runId']}"
  require(root in ('/data/user/0' + base, '/data/data' + base), 'Unexpected app path')
  initial_bindings = None
  phase_facts = {}
  with tempfile.TemporaryDirectory(dir=run_dir) as folder:
    temp_db = Path(folder) / 'application.sqlite'
    for phase, stage in zip(PHASES, run['phases'], strict=True):
      archive_path = run_dir / f'{phase}.tar'
      log = run_dir / f'{phase}.log'
      require(sha256(archive_path) == stage['archiveSha256'], f'{phase}: archive digest')
      require(sha256(log) == stage['logSha256'], f'{phase}: log digest')
      require('All tests passed.' in log.read_text(encoding='utf-8-sig'), f'{phase}: drive result')
      ready = read_json(run_dir / f'{phase}-ready.json')
      restore = read_json(run_dir / f'{phase}-restore.json')
      require(ready == stage['ready'] and restore == stage['restore'], f'{phase}: receipt differs')
      require(ready['platform'] == 'android' and ready['canonical'] and ready['words'] == 47, f'{phase}: application state')
      require(ready['readVariants'] == initial['ready']['readVariants'], f'{phase}: pronunciation identity changed')
      require(ready['pid'] == restore['pid'] and restore['generation'] == 2, f'{phase}: runtime generation')
      expected = (
        ('original', prepared['originalDatabase'], 2, 'current'),
        ('portable', prepared['backupDirectory'] + '/application.sqlite', 1, 'saved'),
        ('safety', prepared['safetyDirectory'] + '/application.sqlite', 2, 'current'),
        ('selected', prepared['selectedDatabase'], 1 if phase == 'prepare' else 2, 'saved'),
      )
      facts = {}
      with tarfile.open(archive_path, 'r:') as archive:
        names = {member.name: member for member in archive.getmembers()}
        for label, remote, cursor, setting in expected:
          facts[label], bindings = read_closed_database(
            archive, names, remote, root, temp_db, cursor, setting,
          )
          require([row[2:] for row in bindings] == items, f'{phase}/{label}: all package bindings')
          if initial_bindings is None:
            initial_bindings = bindings
          require(bindings == initial_bindings, f'{phase}/{label}: local study identities changed')
          if phase != 'prepare' and label != 'selected':
            require(facts[label] == phase_facts['prepare'][label], f'{phase}/{label}: closed original changed')
        check_backup_manifest(archive, prepared['backupDirectory'], root, facts['portable']['sha256'])
        check_backup_manifest(archive, prepared['safetyDirectory'], root, facts['safety']['sha256'])
      phase_facts[phase] = facts
  require(
    phase_facts['prepare']['selected']['sha256'] == prepared['previewDatabaseSha256'],
    'Prepared runtime copy differs from the restore preview',
  )
  read_rows = [row for row in initial_bindings if row[-1] == 'read']
  variants = initial['ready']['readVariants']
  require([row[1] for row in read_rows] == [v['id'] for v in variants], 'Study IDs do not match the UI probe')
  require([(row[4], row[3], row[5], v['ipa']) for row, v in zip(read_rows, variants, strict=True)] == [
    (w['entryId'], w['itemId'], w['revision'], w['displayedIpa']) for w in windows['bindings']
  ], 'Windows and Android pronunciation bindings differ')
  require([row[0] for row in initial_bindings[:2]] == prepared['wordIds'], 'Restored session word IDs differ')
  require([row[1] for row in initial_bindings[:2]] == prepared['studyIds'], 'Restored session study IDs differ')
  return {
    'format': 'wordbook.android-acceptance-closed-databases.v1',
    'runSha256': sha256(run_dir / 'run.json'),
    'physicalAndroidDeviceTested': run['physicalAndroidDeviceTested'],
    'releaseAllowed': False,
    'realUserMigrationAllowed': False,
    'packageHashes': hashes,
    'orderedBindings': len(initial_bindings),
    'matchedWindowsPronunciationBindings': len(read_rows),
    'archives': phase_facts,
    **proof,
  }


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument('evidence_directory', type=Path)
  parser.add_argument('fixture_package', type=Path)
  parser.add_argument('windows_evidence', type=Path)
  args = parser.parse_args()
  result = verify_run(args.evidence_directory, args.fixture_package, args.windows_evidence)
  with (args.evidence_directory / 'closed-databases.json').open('x', encoding='utf-8', newline='\n') as output:
    output.write(json.dumps(result, indent=2, ensure_ascii=False) + '\n')
  print(f"Verified three archives and {result['orderedBindings']} ordered bindings.")


if __name__ == '__main__':
  main()

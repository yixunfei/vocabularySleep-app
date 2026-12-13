"""Exercise Android DocumentsUI for portable backups on a dedicated offline AVD."""

import argparse
import json
import re
import sqlite3
import subprocess
import time
from contextlib import closing
from pathlib import Path
from uuid import uuid4

from run_android_lexicon_directory_picker import DocumentsUi, SHARED
from run_android_lexicon_directory_update_recovery import assert_pid, await_marker, capture
from run_android_lexicon_package_media import package
from run_lexicon_directory_update_recovery import REPO, stop_test_tree
from local_capacity_android import APP, PRIVATE, Device, relative_path, scope, stage_files, stopped, write
from local_directory_android import database_sidecars
from inventory import digest
from verify_local_capacity import read

CHOICES = {'v1': 'LexiconBackupV1.lxb', 'missing': 'LexiconBackupMissing.lxb'}
EXPORT = 'LexiconBackupWritten'
FAULT = 'LexiconBackupFault'
MOVED = 'LexiconBackupMoved.lxb'
PICKER_CACHE = 'cache/lexicon-package-picker'
MEDIA = 'Plan636Media'
MOVED_MEDIA = 'Plan636MediaMoved'
LOCAL_MIME = {'sample.png': 'image/png', 'sample.jpeg': 'image/jpeg',
              'sample.webp': 'image/webp', 'sample.wav': 'audio/wav'}


def stage_inputs(device, args, target):
    device.private('mkdir', '-p', PRIVATE)
    for label, source in (('old', 'baseline'), ('new', 'package')):
        root = args.fixture/source
        _, files = package(root)
        stage_files(device, scope(f'bkpicker{label}'), root,
                    {name: root/name for name in files}, files, args.out)
    device.private('mkdir', target)
    device.private('touch', f'{target}/.practice-process-test')
    for name in (*CHOICES.values(), MOVED, EXPORT, FAULT,
                 'LexiconBackupV2.lxb', MEDIA, MOVED_MEDIA):
        assert device.read('shell', f'test ! -e {SHARED}/{name} && echo absent') == 'absent'
    device.read('shell', 'mkdir', '-p', f'{SHARED}/{EXPORT}', f'{SHARED}/{FAULT}')
    device.read('shell', f'printf %s preserved > {SHARED}/{FAULT}/keep.txt')


def stage_backups(device, args, target, prepared):
    copies = {}
    for version in ('v1', 'v2'):
        source = f'{target}/{relative_path(prepared[version])}'
        names = [relative_path(name.removeprefix(source+'/'))
                 for name in device.private('find', source, '-type', 'f').splitlines()]
        local = args.out/version
        copies[version] = capture(device, source, names, local)
        manifest = read(local/'manifest.json')
        assert manifest['format'] == f'lexicon.application-backup.{version}' and len(manifest['packages']) == 2
        assert manifest['database']['sha256'] == copies[version]['application.sqlite']
    frozen = f"content/media/{prepared['frozen']}"
    assert frozen in copies['v2'] and frozen not in copies['v1']
    choices = dict(CHOICES, v2='LexiconBackupV2.lxb') if args.local_media else CHOICES
    for choice, label in choices.items():
        version = 'v1' if choice == 'v1' else 'v2'
        for path, expected in copies[version].items():
            if choice == 'missing' and path == frozen:
                continue
            remote = f'{SHARED}/{label}/{path}'
            device.read('shell', 'mkdir', '-p', remote.rsplit('/', 1)[0])
            device.read('push', str(args.out/version/path), remote)
            assert device.read('shell', 'sha256sum', remote).split()[0] == expected
    return copies['v2']


def capture_written_backup(device, args, exported, fixture):
    name = exported['directory']
    assert re.fullmatch(r'b-[a-f0-9]{32}\.lxb', name) and exported['display'] == f'{EXPORT}/{name}'
    remote = f'{SHARED}/{EXPORT}/{name}'
    local = args.out/'exported'
    names = [relative_path(path.removeprefix(remote+'/'))
             for path in device.read('shell', 'find', remote, '-type', 'f').splitlines()]
    assert len(names) == len(fixture) and set(names) == fixture.keys()
    # adb pull cannot create long Windows paths under some evidence roots.
    files = {}
    for path in names:
        output = local/path
        output.parent.mkdir(parents=True, exist_ok=True)
        with output.open('xb') as stream:
            subprocess.run([*device.adb, 'exec-out', 'cat', f'{remote}/{path}'], stdout=stream, check=True)
        files[path] = digest(output)
    assert all(files[path] == value for path, value in fixture.items() if path.startswith('content/'))
    manifest = read(local/'manifest.json')
    version = 'v3' if args.local_media else 'v2'
    assert manifest['format'] == f'lexicon.application-backup.{version}' and manifest['release_allowed'] is False
    assert manifest['packages'] == read(args.out/'v2/manifest.json')['packages']
    assert manifest['database']['sha256'] == files['application.sqlite']
    assert manifest['database']['bytes'] == (local/'application.sqlite').stat().st_size
    return remote, files


def pick_local_media(device, args, target, documents, marker):
    files = marker('media-fixtures')['files']
    assert {name: meta['mimeType'] for name, meta in files.items()} == LOCAL_MIME
    private = f'{target}/media-fixtures'
    captured = capture(device, private, list(LOCAL_MIME), args.out/'media-input')
    for name, meta in files.items():
        file = args.out/'media-input'/name
        assert captured[name] == meta['sha256'] and file.stat().st_size == meta['bytes']
    folder = f'{SHARED}/{MEDIA}'
    device.read('shell', 'mkdir', folder)
    for name, meta in files.items():
        source = f'{folder}/{name}'
        device.read('push', str(args.out/'media-input'/name), source)
        assert device.read('shell', 'sha256sum', source).split()[0] == meta['sha256']
    for name in LOCAL_MIME:
        marker(f'attach-{Path(name).suffix[1:]}')
        documents.open_documents()
        documents.tap(MEDIA, lambda n: documents.documents(n) and n['text'] == MEDIA)
        documents.tap(name, lambda n: documents.documents(n) and n['text'] == name)
    marker('attachments-picked')
    device.read('shell', 'mv', folder, f'{SHARED}/{MOVED_MEDIA}')
    assert device.read('shell', f'test ! -e {folder} && echo absent') == 'absent'
    device.private('rm', *(f'{private}/{name}' for name in LOCAL_MIME))
    device.private('rmdir', private)
    return {f"content/media/{meta['sha256']}": meta['sha256'] for meta in files.values()}


def stage_abandoned_cache(device, target):
    stopped(device)
    stale = f'{PICKER_CACHE}/{uuid4()}'
    link = f'{PICKER_CACHE}/{uuid4()}'
    unowned = f'{PICKER_CACHE}/keep-{uuid4()}.txt'
    outside = f'{target}/cache-link-target'
    device.private('mkdir', '-p', f'{stale}/partial')
    device.private('mkdir', outside)
    device.private('touch', f'{stale}/partial/application.sqlite', unowned, f'{outside}/keep.txt')
    device.private('ln', '-s', outside, link)
    device.private('ln', '-s', outside, f'{stale}/partial/outside')
    assert device.private('readlink', link) == device.private('readlink', f'{stale}/partial/outside') == outside
    return stale, link, unowned, outside


def check_abandoned_cache(device, args, prepared, paths):
    stale, link, unowned, outside = paths
    deadline = time.monotonic() + 15
    while stale.rsplit('/', 1)[1] in device.private('ls', '-A', PICKER_CACHE).splitlines():
        assert time.monotonic() < deadline, 'Abandoned picker staging survived the next process startup'
        time.sleep(0.25)
    assert device.private('readlink', link) == outside
    assert unowned.rsplit('/', 1)[1] in device.private('ls', '-A', PICKER_CACHE).splitlines()
    assert device.private('ls', '-A', outside) == 'keep.txt'
    device.private('rm', link, unowned)
    write(args.out/'cache-restart.json', dict(
        format='wordbook.p4.android-picker-cache-restart.v1', pid=prepared['pid'],
        apkSha256=digest(args.apk), simulatedAbandonedCopy=True, staleTokenRemoved=True,
        unownedFilePreserved=True, directLinkPreserved=True, linkTargetPreserved=True,
        physicalAndroidDeviceTested=False))


def exercise(device, args, target):
    documents = DocumentsUi(device, args.out)
    abandoned = stage_abandoned_cache(device, target) if args.check_abandoned_cache else None
    for phase in ('pick', 'reopen'):
        device.read('shell', 'am', 'force-stop', APP)
        device.read('shell', f"run-as {APP} sh -c 'printf %s {phase} > {target}/.backup-picker-phase.txt'")
        command = [str(args.flutter), 'drive', '--profile', '--no-pub', '--keep-app-running',
                   '--timeout=720', '-d', args.device, '--target', 'integration_test/lexicon_android_backup_picker_test.dart',
                   '--driver', 'test_driver/lexicon_android_acceptance.dart', '--use-application-binary', str(args.apk)]
        with (args.out/f'{phase}.log').open('x', encoding='utf-8') as log:
            process = subprocess.Popen(command, cwd=REPO, stdout=log, stderr=subprocess.STDOUT,
                                       creationflags=subprocess.CREATE_NO_WINDOW)
            try:
                if phase == 'pick':
                    def marker(name):
                        value = await_marker(device, target, f'backup-picker-{name}.json', process)
                        assert_pid(device, target, value['pid'])
                        return value

                    prepared = marker('prepared')
                    if abandoned is not None:
                        check_abandoned_cache(device, args, prepared, abandoned)
                    fixture = stage_backups(device, args, target, prepared)
                    if args.local_media:
                        fixture.update(pick_local_media(device, args, target, documents, marker))
                    marker('export-cancel')
                    documents.cancel()
                    marker('export-fault')
                    documents.choose(FAULT)
                    failure = marker('export-failed')
                    assert re.fullmatch(r'b-[a-f0-9]{32}\.lxb', failure['directory'])
                    assert device.read('shell', 'ls', '-A', f'{SHARED}/{FAULT}') == 'keep.txt'
                    assert device.read('shell', 'cat', f'{SHARED}/{FAULT}/keep.txt') == 'preserved'
                    marker('export-pick')
                    documents.choose(EXPORT)
                    exported = marker('exported')
                    remote, backup = capture_written_backup(device, args, exported, fixture)
                    marker('cancel')
                    documents.cancel()
                    for choice, folder in CHOICES.items():
                        marker(choice)
                        documents.choose(folder)
                    marker('v2')
                    if args.local_media:
                        documents.choose('LexiconBackupV2.lxb')
                        marker('v3')
                    documents.choose(f"{EXPORT}/{exported['directory']}")
                    marker('preview')
                    assert not device.private('ls', '-A', PICKER_CACHE)
                    device.read('shell', 'mv', remote, f'{SHARED}/{MOVED}')
                    assert device.read('shell', f'test ! -e {remote} && echo absent') == 'absent'
                    device.private('touch', f'{target}/backup-picker-source-moved')
                assert process.wait(timeout=420) == 0
                if phase == 'pick':
                    # The driver can exit immediately after the final marker.
                    confirmed = json.loads(device.private('cat', f'{target}/backup-picker-confirmed.json'))
                    assert_pid(device, target, confirmed['pid'])
            finally:
                stop_test_tree(process)
        device.read('shell', 'am', 'force-stop', APP)
        stopped(device)
        assert 'All tests passed.' in (args.out/f'{phase}.log').read_text(encoding='utf-8')
        print(f'Completed Android backup {phase}', flush=True)
    return prepared, confirmed, backup


def verify_closed(device, args, target, prepared, confirmed, backup):
    database = relative_path(confirmed['database'])
    restore = database.rsplit('/', 1)[0]
    assert Path(restore).parent.as_posix() == 'r' and confirmed['generation'] == 2
    original = 'support/vocabulary.db'
    names = [database, original, 'backup-picker-prepared.json', 'backup-picker-confirmed.json',
             'backup-picker-export-failed.json', 'backup-picker-exported.json',
             'backup-picker-reopened.json', f'{restore}/restored_from.json']
    for path in (original, database):
        for suffix, size in database_sidecars(device, target, path).items():
            assert suffix == '-shm' or suffix == '-wal' and size == 0
            names.append(f'{path}{suffix}')
    payload = {f'{restore}/{name}': sha for name, sha in backup.items() if name.startswith('content/')}
    safety = None
    if args.local_media:
        safety = relative_path(confirmed['safety'])
        assert Path(safety).parent.as_posix() == 'b'
        names += ['backup-picker-media-fixtures.json', 'backup-picker-attachments-picked.json',
                  'lexicon-runtime.sqlite', f'{safety}/application.sqlite', f'{safety}/manifest.json']
        payload.update({f'{safety}/{name}': sha for name, sha in backup.items() if name.startswith('content/')})
    closed = args.out/'closed'
    captured = capture(device, target, [*names, *payload], closed)
    assert all(captured[name] == expected for name, expected in payload.items())
    reopened = read(closed/'backup-picker-reopened.json')
    assert prepared['pid'] == confirmed['pid'] != reopened['pid'] and reopened['generation'] == 2
    receipt = read(closed/f'{restore}/restored_from.json')
    assert receipt['source_database_sha256'] == backup['application.sqlite']
    assert receipt['packages'] == read(args.out/'exported/manifest.json')['packages']
    for path, expected in ((original, 'current'), (database, 'saved')):
        with closing(sqlite3.connect((closed/path).as_uri()+'?mode=ro&immutable=1', uri=True)) as db:
            assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
            assert not db.execute('PRAGMA foreign_key_check').fetchall()
            assert db.execute("SELECT value FROM settings WHERE key='backupPickerProbe'").fetchall() == [(expected,)]
            assert db.execute('SELECT book_id,package_id,generation FROM v2_active_content').fetchall() == [
                (prepared['book'], prepared['activePackage'], 2)]
            assert db.execute('SELECT book_id,package_id FROM v2_content_packages ORDER BY 1,2').fetchall() == [
                (row['book_id'], row['package_id']) for row in receipt['packages']]
            assert db.execute('SELECT sha256,bytes FROM v2_frozen_media').fetchall() == [(prepared['frozen'], 4)]
    extra = verify_local_media(args, closed, backup, captured, original, database, safety, reopened) if safety else {}
    write(args.out/'evidence.json', dict(format='wordbook.p4.android-backup-picker.v3' if extra else
          'wordbook.p4.android-backup-picker.v2',
          cancelled=True, v1Preview=True, missingFrozenPayloadRejected=True, nativeCacheReleased=True,
          exportCancelled=True, exportPayloadMismatchRejected=True, failedDestinationClean=True,
          preexistingFilePreserved=True, exported=read(closed/'backup-picker-exported.json'),
          sourceMovedBeforeConfirm=True, physicalAndroidDevice=False, releaseAllowed=False,
          realUserMigrationAllowed=False, archiveSha256=captured,
          **{('v3SourceSha256' if extra else 'v2SourceSha256'): backup},
          prepared=prepared, confirmed=confirmed, reopened=reopened, **extra,
          uiSha256={path.name: digest(path) for path in sorted(args.out.glob('window-*.xml'))}))


def verify_local_media(args, closed, backup, captured, original, database, safety, reopened):
    fixture = read(closed/'backup-picker-media-fixtures.json')
    files = fixture['files']
    decoded = reopened['localMedia']
    assert decoded['files'] == files and 2000 < decoded['playbackMillis'] < 12000
    assert decoded['decoded'].keys() == {name for name in LOCAL_MIME if not name.endswith('.wav')}
    assert all(abs(size['width']/size['height']-1.2) < .02 for size in decoded['decoded'].values())
    safe_db = f'{safety}/application.sqlite'
    safe_manifest = read(closed/f'{safety}/manifest.json')
    assert safe_manifest['format'] == 'lexicon.application-backup.v3'
    assert safe_manifest['database']['sha256'] == captured[safe_db]
    expected = sorted((meta['sha256'], meta['bytes'], meta['mimeType']) for meta in files.values())
    for path, setting in ((original, 'current'), (database, 'saved'), (safe_db, 'current')):
        with closing(sqlite3.connect((closed/path).as_uri()+'?mode=ro&immutable=1', uri=True)) as db:
            assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
            assert not db.execute('PRAGMA foreign_key_check').fetchall()
            assert db.execute('SELECT sha256, bytes, mime_type FROM v2_local_media ORDER BY sha256').fetchall() == expected
            assert db.execute('SELECT value FROM settings WHERE key=?', ('backupPickerProbe',)).fetchall() == [(setting,)]
            ops = db.execute('SELECT ops_json FROM v2_overlays WHERE study_id=?', (reopened['studyId'],)).fetchone()[0]
            assert all(meta['sha256'] in ops for meta in files.values())
    for meta in files.values():
        assert backup[f"content/media/{meta['sha256']}"] == meta['sha256']
    return dict(localInputsMovedBeforeSave=True, v2Preview=True, safetySnapshotVerified=True,
                apkSha256=digest(args.apk), logSha256={
                    phase: digest(args.out/f'{phase}.log') for phase in ('pick', 'reopen')})


def main():
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('adb', 'flutter', 'apk', 'fixture', 'out'):
        parser.add_argument(f'--{key}', required=True, type=lambda value: Path(value).resolve())
    parser.add_argument('--device', required=True)
    parser.add_argument('--avd', required=True)
    parser.add_argument('--check-abandoned-cache', action='store_true')
    parser.add_argument('--local-media', action='store_true',
                        help='use an APK built with LEXICON_BACKUP_PICKER_LOCAL_MEDIA=true')
    args = parser.parse_args()
    device = Device(args.adb, args.device, args.avd)
    args.out.mkdir()
    target = scope('bkpickerapp')
    stage_inputs(device, args, target)
    prepared, confirmed, backup = exercise(device, args, target)
    verify_closed(device, args, target, prepared, confirmed, backup)


if __name__ == '__main__':
    main()

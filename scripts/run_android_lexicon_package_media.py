"""Run the Android package-media acceptance on a fresh, dedicated offline AVD."""

import argparse
import json
import sqlite3
import subprocess
from contextlib import closing
from pathlib import Path

from run_android_lexicon_directory_picker import DocumentsUi, MOVED, SHARED, VALID
from run_android_lexicon_directory_update_recovery import assert_pid, await_marker, capture, sidecars
from run_lexicon_directory_update_recovery import REPO, stop_test_tree
from local_capacity_android import APP, PRIVATE, Device, relative_path, scope, stage_files, stopped, write
from inventory import digest


def package(root):
    manifest = json.loads((root / 'manifest.json').read_bytes())
    files = {'manifest.json': digest(root / 'manifest.json')}
    files.update({relative_path(member['path']): member['sha256'] for member in manifest['files']})
    assert all(digest(root / name) == expected for name, expected in files.items())
    return manifest['book']['book_id'], files


def prepare(device, args, target):
    baseline = args.fixture / 'baseline'
    book, old = package(baseline)
    current = args.fixture / 'package'
    current_book, new = package(current)
    assert book == current_book and len(new) == len(old) + 2
    device.private('mkdir', '-p', PRIVATE)
    stage_files(device, scope('mediabaseline'), baseline,
                {name: baseline / name for name in old}, old, args.out)
    device.private('mkdir', target)
    device.private('touch', f'{target}/.practice-process-test')
    for folder in (VALID, MOVED):
        assert device.read('shell', f'test ! -e {SHARED}/{folder} && echo absent') == 'absent'
    device.read('shell', 'mkdir', '-p', f'{SHARED}/{VALID}')
    for name, expected in new.items():
        remote = f'{SHARED}/{VALID}/{name}'
        device.read('push', str(current / name), remote)
        assert device.read('shell', 'sha256sum', remote).split()[0] == expected
    return book, old, new


def exercise(device, args, target):
    ui = DocumentsUi(device, args.out)
    for phase in ('android-picker', 'reopen'):
        defines = dict(PRACTICE_PROCESS_TEST_BASE=PRIVATE, PRACTICE_PROCESS_TEST_ROOT=target,
                       PRACTICE_PROCESS_TEST_PHASE=phase, LEXICON_MEDIA_BASELINE=scope('mediabaseline'))
        cmd = [str(args.flutter), 'test', 'integration_test/lexicon_package_media_test.dart',
               '-d', args.device, '--no-pub', '--no-uninstall', '--reporter', 'expanded',
               *(f'--dart-define={key}={value}' for key, value in defines.items())]
        with (args.out / f'{phase}.log').open('x', encoding='utf-8') as log:
            process = subprocess.Popen(cmd, cwd=REPO, stdout=log, stderr=subprocess.STDOUT,
                                       creationflags=subprocess.CREATE_NO_WINDOW)
            try:
                if phase == 'android-picker':
                    ready = await_marker(device, target, 'media-picker-ready.json', process)
                    assert_pid(device, target, ready['pid'])
                    ui.choose(VALID)
                    preview = await_marker(device, target, 'media-picker-preview.json', process)
                    assert_pid(device, target, preview['pid'])
                    assert not device.private('ls', '-A', 'cache/lexicon-package-picker')
                    device.read('shell', 'mv', f'{SHARED}/{VALID}', f'{SHARED}/{MOVED}')
                    assert device.read('shell', f'test ! -e {SHARED}/{VALID} && echo absent') == 'absent'
                    device.private('touch', f'{target}/media-picker-source-removed')
                assert process.wait(timeout=420) == 0
            finally:
                stop_test_tree(process)
        device.read('shell', 'am', 'force-stop', APP)
        stopped(device)
        print(f'Completed Android package media phase {phase}', flush=True)


def main():
    if not __debug__:
        raise RuntimeError('verification requires assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('adb', 'flutter', 'out', 'fixture'):
        parser.add_argument(f'--{key}', required=True, type=lambda value: Path(value).resolve())
    parser.add_argument('--device', required=True)
    parser.add_argument('--avd', required=True)
    args = parser.parse_args()
    args.out.mkdir()
    device = Device(args.adb, args.device, args.avd)
    target = scope('mediaapp')
    book, old, new = prepare(device, args, target)
    exercise(device, args, target)
    assert not sidecars(device, target)
    root = args.out / 'closed'
    reports = ['package-media-android-picker.json', 'package-media-reopen.json']
    packages = {f"content/versions/{book}/{files['manifest.json']}/{name}": value
                for files in (old, new) for name, value in files.items()}
    db_file = 'support/vocabulary.db'
    archived = capture(device, target, [*reports, db_file, *packages], root)
    assert all(archived[name] == sha for name, sha in packages.items())
    first, last = runs = [json.loads((root / name).read_bytes()) for name in reports]
    assert first['pid'] != last['pid'] and first['studyId'] == last['studyId']
    for run in runs:
        assert (run['packageId'], run['platform'], run['audioCompleted']) == (new['manifest.json'], 'android', True)
        assert run['elapsedMs'] >= 2000 and all(n > 0 for n in run['decodedImage'])
    with closing(sqlite3.connect((root/db_file).as_uri() + '?mode=ro&immutable=1', uri=True)) as db:
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
        assert not db.execute('PRAGMA foreign_key_check').fetchall()
        assert db.execute('SELECT book_id,package_id,generation FROM v2_active_content').fetchall() == [
            (book, new['manifest.json'], 2)]
        assert db.execute('SELECT expected_generation,resulting_generation,reused FROM v2_app_updates').fetchall() == [(1, 2, 1)]
    write(args.out / 'evidence.json', dict(format='wordbook.p4.package-media-android.v1', runs=runs,
          releaseAllowed=False, realUserMigrationAllowed=False, bookId=book, archivedSha256=archived,
          sourceMovedBeforeConfirm=True, nativeCacheReleased=True, physicalAndroidDevice=False,
          sdk=device.read('shell', 'getprop', 'ro.build.version.sdk'),
          windowsSha256={path.name: digest(path) for path in sorted(args.out.glob('window-*.xml'))}))


if __name__ == '__main__':
    main()

"""Exercise DocumentsUI with a Windows-made .lxb on a dedicated offline AVD."""

import argparse
import json
import subprocess
from pathlib import Path

from inventory import digest
from local_capacity_android import APP, PRIVATE, Device, relative_path, scope, stage_files, stopped, write
from local_directory_android import database_sidecars
from run_android_lexicon_directory_picker import DocumentsUi, SHARED
from run_android_lexicon_directory_update_recovery import assert_pid, await_marker, capture
from run_android_lexicon_package_media import package
from run_lexicon_directory_update_recovery import REPO, stop_test_tree
from verify_local_capacity import read


INCOMING = 'LexiconWindows.lxb'
MOVED = 'LexiconWindowsMoved.lxb'


def stage(device, args, target):
    device.private('mkdir', '-p', PRIVATE)
    device.private('mkdir', target)
    device.private('touch', f'{target}/.practice-process-test')
    _, seed = package(args.seed)
    staged = stage_files(device, f'{target}/seed', args.seed, {name: args.seed/name for name in seed}, seed, args.out)
    for folder in (INCOMING, MOVED):
        assert device.read('shell', f'test ! -e {SHARED}/{folder} && echo absent') == 'absent'
    manifest = read(args.backup/'manifest.json')
    assert manifest['format'] == 'lexicon.application-backup.v2' and manifest['release_allowed'] is False
    files = {}
    for path in sorted(args.backup.rglob('*')):
        if path.is_file():
            name = relative_path(path.relative_to(args.backup).as_posix())
            remote = f'{SHARED}/{INCOMING}/{name}'
            device.read('shell', 'mkdir', '-p', remote.rsplit('/', 1)[0])
            device.read('push', str(path), remote)
            files[name] = device.read('shell', 'sha256sum', remote).split()[0]
            assert files[name] == digest(path), name
    assert len(files) == 13 and files['application.sqlite'] == manifest['database']['sha256']
    return staged, files


def exercise(device, args, target):
    documents = DocumentsUi(device, args.out)
    for phase in ('restore', 'reopen'):
        device.private('sh', '-c', f"'printf %s {phase} > {target}/transfer-phase.txt'")
        command = [str(args.flutter), 'drive', '--profile', '--no-pub', '--keep-app-running',
                   '--timeout=480', '-d', args.device, '--target', 'integration_test/lexicon_portable_transfer_test.dart',
                   '--driver', 'test_driver/lexicon_android_acceptance.dart', '--use-application-binary', str(args.apk)]
        log_path = args.out/f'{phase}.log'
        with log_path.open('x', encoding='utf-8') as log:
            process = subprocess.Popen(command, cwd=REPO, stdout=log, stderr=subprocess.STDOUT,
                                       creationflags=subprocess.CREATE_NO_WINDOW)
            try:
                if phase == 'restore':
                    for marker in ('pick', 'preview'):
                        info = await_marker(device, target, f'transfer-{marker}.json', process)
                        assert_pid(device, target, info['pid'])
                        if marker == 'pick':
                            documents.choose(INCOMING)
                    assert not device.private('ls', '-A', 'cache/lexicon-package-picker')
                    device.read('shell', 'mv', f'{SHARED}/{INCOMING}', f'{SHARED}/{MOVED}')
                    assert device.read('shell', f'test ! -e {SHARED}/{INCOMING} && echo absent') == 'absent'
                    device.private('touch', f'{target}/transfer-source-moved')
                assert process.wait(timeout=400) == 0, log_path
            finally:
                stop_test_tree(process)
                device.read('shell', 'am', 'force-stop', APP)
        stopped(device)
        assert 'All tests passed.' in log_path.read_text(encoding='utf-8')


def main():
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('adb', 'flutter', 'apk', 'seed', 'backup', 'out'):
        parser.add_argument(f'--{key}', type=lambda value: Path(value).resolve(), required=True)
    for key in ('device', 'avd'):
        parser.add_argument(f'--{key}', required=True)
    args = parser.parse_args()
    device = Device(args.adb, args.device, args.avd)
    stopped(device)
    args.out.mkdir()
    target = scope('crossportable')
    seed, files = stage(device, args, target)
    exercise(device, args, target)
    markers = ['transfer-confirmed.json', 'transfer-reopened.json', 'transfer-pick.json', 'transfer-preview.json']
    for marker in markers:
        device.private('test', '-f', f'{target}/{marker}')
    confirmed = json.loads(device.private('cat', f'{target}/transfer-confirmed.json'))
    restored_db = relative_path(confirmed['database'])
    restored = restored_db.rsplit('/', 1)[0]
    safety = relative_path(confirmed['safety'])
    assert not any(database_sidecars(device, target, db) for db in ('support/vocabulary.db', restored_db))
    safety_paths = [relative_path(path.removeprefix(target+'/'))
                    for path in device.private('find', f'{target}/{safety}', '-type', 'f').splitlines()]
    assert len(safety_paths) == len(seed) + 2
    names = [*markers, 'support/vocabulary.db', 'lexicon-runtime.sqlite', restored_db, f'{restored}/restored_from.json',
             *safety_paths, *(f'{restored}/{name}' for name in files if name.startswith('content/'))]
    archive = capture(device, target, names, args.out/'closed')
    write(args.out/'transport.json', dict(
        apkSha256=digest(args.apk), windowsBackupSha256=files, seedFileSha256=seed,
        closedFilesSha256=archive, sourceMovedBeforeConfirm=True, nativeCacheReleased=True,
        logsSha256={phase: digest(args.out/f'{phase}.log') for phase in ('restore', 'reopen')},
        uiSha256={path.name: digest(path) for path in sorted(args.out.glob('window-*.xml'))},
    ))
    print(f'Verified {len(files)} incoming and {len(archive)} closed files.')


if __name__ == '__main__':
    main()

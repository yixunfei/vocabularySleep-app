"""Stage the pinned Windows directory backup, select it in DocumentsUI and archive the result."""

import argparse
import json
import re
import shutil
import subprocess
import time
from pathlib import Path

from inventory import digest
from local_capacity_android import APP, PRIVATE, Device, extract_batch, relative_path, scope, stage_files, stopped, write
from local_directory_android import database_sidecars
from run_android_lexicon_directory_picker import DocumentsUi, SHARED
from run_android_lexicon_directory_update_recovery import assert_pid, await_marker
from run_android_lexicon_package_media import package
from run_lexicon_directory_update_recovery import REPO, stop_test_tree
from verify_local_capacity import read


INCOMING = 'WindowsDirectory.lxb'
MOVED = 'WindowsDirectoryMoved.lxb'
PICKER_CACHE = 'cache/lexicon-package-picker'


def available(device):
    blocks, count = device.read('shell', "stat -f -c '%S %a' /data").split()
    return int(blocks) * int(count)


def stage(device, target, args):
    source = args.backup
    files = {path.relative_to(source).as_posix(): path for path in source.rglob('*') if path.is_file()}
    assert len(files) == 4074
    manifest = read(source/'manifest.json')
    assert manifest['format'] == 'lexicon.application-backup.v1' and manifest['release_allowed'] is False
    assert len(manifest['packages']) == 967
    assert manifest['database']['sha256'] == read(args.baseline)['databases']['backup']['sha256']
    size = sum(path.stat().st_size for path in files.values())
    space = available(device)
    # External source, private SAF staging and restored copy share /data here.
    if space <= 3 * size:
        raise ValueError(f'Need three copies of the portable archive ({3*size} bytes), available {space}')
    host = shutil.disk_usage(args.out).free
    if host < 4 * size:
        raise ValueError(f'Need room for guest copies and closed archive, host has {host} bytes')
    expected = {name: digest(path) for name, path in files.items()}
    assert expected['application.sqlite'] == manifest['database']['sha256']
    for folder in (INCOMING, MOVED):
        assert device.read('shell', f'test ! -e {SHARED}/{folder} && echo absent') == 'absent'
    device.read('shell', 'mkdir', '-p', SHARED)
    remote = f'{SHARED}/{INCOMING}'
    print(f'Staging {len(files)} files ({size} bytes) with {space} bytes free', flush=True)
    device.read('push', str(source), remote)
    paths = sorted(relative_path(name) for name in files)
    actual = {}
    for offset in range(0, len(paths), 50):
        args_batch = [f'{remote}/{name}' for name in paths[offset:offset+50]]
        lines = device.read('shell', 'sha256sum', *args_batch)
        for row in lines.splitlines():
            sha, path = row.split(maxsplit=1)
            assert path.startswith(remote+'/')
            actual[path.removeprefix(remote+'/')] = sha
    assert actual == expected
    device.private('mkdir', '-p', PRIVATE)
    device.private('mkdir', target)
    device.private('touch', f'{target}/.practice-process-test')
    _, seed = package(args.seed)
    stage_files(device, f'{target}/seed', args.seed, {name: args.seed/name for name in seed}, seed, args.out)
    metrics = dict(beforeStageBytes=space, afterStageBytes=available(device), sourceBytes=size)
    write(args.out/'staged.json', dict(inputFilesSha256=actual, seedFilesSha256=seed, **metrics))
    print('Device read back the complete Windows archive', flush=True)
    return expected, seed, metrics


def measure_picker_copy(device, backup, grant, process):
    # LexiconDocumentTree stages package files in manifest order. The last
    # declared payload reaching its full size marks the end of native copying.
    package = read(backup/'manifest.json')['packages'][-1]
    base = f"content/versions/{package['book_id']}/{package['package_id']}"
    member = read(backup/base/'manifest.json')['files'][-1]
    path = relative_path(f"{base}/{member['path']}")
    deadline = time.monotonic() + 1200
    while process.poll() is None and time.monotonic() < deadline:
        command = (f"'for slot in {PICKER_CACHE}/*; do "
                   f"stat -c %s \"$slot/{path}\" 2>/dev/null || true; done'")
        try:
            size = device.private('sh', '-c', command)
        except subprocess.CalledProcessError:
            time.sleep(1)
            continue
        if size == str(member['bytes']):
            return (time.monotonic_ns() - grant) // 1000
        time.sleep(.25)
    raise TimeoutError(f'Could not observe the final staged payload {path}')


def restore_and_reopen(device, target, args, metrics):
    documents = DocumentsUi(device, args.out)
    timing = {}
    expected_apk = digest(args.apk)
    for phase in ('restore', 'reopen'):
        device.private('sh', '-c', f"'printf %s {phase} > {target}/full-transfer-phase'")
        command = [str(args.flutter), 'drive', '--profile', '--no-pub', '--keep-app-running',
                   '--timeout=4900', '-d', args.device,
                   '--target', 'integration_test/lexicon_android_full_backup_transfer_test.dart',
                   '--driver', 'test_driver/lexicon_full_restore_acceptance.dart',
                   '--use-application-binary', str(args.apk)]
        log_path = args.out/f'{phase}.log'
        with log_path.open('x', encoding='utf-8') as log:
            process = subprocess.Popen(command, cwd=REPO, stdout=log, stderr=subprocess.STDOUT,
                                       creationflags=subprocess.CREATE_NO_WINDOW)
            try:
                if phase == 'restore':
                    pick = await_marker(device, target, 'full-transfer-pick.json', process)
                    assert_pid(device, target, pick['pid'])
                    grant = documents.choose(INCOMING)
                    print('Windows backup selected through DocumentsUI', flush=True)
                    if args.measure_staging:
                        timing['grantToLastStagedPayloadMicros'] = measure_picker_copy(device, args.backup, grant, process)
                        print(f'Last staged payload ready: {timing}', flush=True)
                    preview = await_marker(device, target, 'full-transfer-preview.json', process, timeout=3000)
                    if args.measure_staging:
                        timing['grantToPreviewMicros'] = (time.monotonic_ns() - grant) // 1000
                    assert_pid(device, target, preview['pid'])
                    assert preview['pid'] == pick['pid']
                    assert not device.private('ls', '-A', 'cache/lexicon-package-picker')
                    metrics['afterPreviewBytes'] = available(device)
                    device.read('shell', 'mv', f'{SHARED}/{INCOMING}', f'{SHARED}/{MOVED}')
                    assert device.read('shell', f'test ! -e {SHARED}/{INCOMING} && echo absent') == 'absent'
                    device.private('touch', f'{target}/full-transfer-source-moved')
                    print('Preview ready, external backup moved before confirmation', flush=True)
                assert process.wait(timeout=3200) == 0, log_path
            finally:
                stop_test_tree(process)
                device.read('shell', 'am', 'force-stop', APP)
        stopped(device)
        assert 'All tests passed.' in log_path.read_text(encoding='utf-8')
        installed_path = device.read('shell', 'pm', 'path', APP).removeprefix('package:')
        assert re.fullmatch(r'/data/app/[A-Za-z0-9_=/~.-]+/base.apk', installed_path)
        assert device.read('shell', 'sha256sum', installed_path).split()[0] == expected_apk
        metrics[f'after{phase.capitalize()}Bytes'] = available(device)
        print(f'Android {phase} process completed', flush=True)
    return timing


def export(device, target, args, files, seed, metrics, timing):
    confirmed = json.loads(device.private('cat', f'{target}/full-transfer-confirmed.json'))
    restored_db = relative_path(confirmed['database'])
    restored = restored_db.rsplit('/', 1)[0]
    safety = relative_path(confirmed['safety'])
    assert not any(database_sidecars(device, target, db) for db in ('support/vocabulary.db', restored_db))
    safety_paths = [relative_path(path.removeprefix(target+'/'))
                    for path in device.private('find', f'{target}/{safety}', '-type', 'f').splitlines()]
    assert len(safety_paths) == len(seed) + 2
    names = [*(f'full-transfer-{phase}.json' for phase in ('pick', 'preview', 'confirmed', 'reopened')),
             'support/vocabulary.db', 'lexicon-runtime.sqlite', restored_db, f'{restored}/restored_from.json',
             *safety_paths, *(f'{restored}/{name}' for name in files if name.startswith('content/'))]
    expected = device.hashes(target, names)
    output = args.out/'closed'
    output.mkdir()
    for offset in range(0, len(names), 50):
        extract_batch(device, target, names[offset:offset+50], expected, output)
    write(args.out/'transport.json', dict(
        apkSha256=digest(args.apk), closedFilesSha256=expected, storage=metrics,
        sourceMovedBeforeConfirm=True, nativeCacheReleased=True,
        **({'pickerTiming': timing} if timing else {}),
        logSha256={phase: digest(args.out/f'{phase}.log') for phase in ('restore', 'reopen')},
        uiSha256={path.name: digest(path) for path in sorted(args.out.glob('window-*.xml'))}))


def main():
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('adb', 'flutter', 'apk', 'seed', 'backup', 'baseline', 'out'):
        parser.add_argument(f'--{key}', type=lambda value: Path(value).resolve(), required=True)
    for key in ('device', 'avd'):
        parser.add_argument(f'--{key}', required=True)
    parser.add_argument('--measure-staging', action='store_true')
    args = parser.parse_args()
    device = Device(args.adb, args.device, args.avd)
    stopped(device)
    args.out.mkdir()
    target = scope('fullcross967')
    files, seed, metrics = stage(device, target, args)
    timing = restore_and_reopen(device, target, args, metrics)
    export(device, target, args, files, seed, metrics, timing)
    print('Closed restore exported and hashed.', flush=True)


if __name__ == '__main__':
    main()

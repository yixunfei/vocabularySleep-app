"""Stage and export a 32-book backup probe on a dedicated offline AVD."""

import argparse
import json
import subprocess
from pathlib import Path

from inventory import digest
from local_capacity_android import (
    APP, Device, extract_batch, relative_path, scope, stage_files, stopped, write,
)
from verify_local_capacity import eligible_books, owned, read


def fixture_files(source, fixture):
    proof = read(owned(source, 'android-extraction.json'))
    if proof['mode'] != 'canonical' or proof['fixtureSha256'] != digest(fixture):
        raise ValueError('the archived source must be the canonical fixture')
    paths = ['support/vocabulary.db']
    books = eligible_books(read(fixture))
    if len(books) != 32:
        raise ValueError('the backup probe requires all 32 eligible books')
    for book in books:
        prefix = relative_path(f"content/versions/{book['bookId']}/{book['packageSha256']}")
        manifest = owned(source, f'{prefix}/manifest.json')
        if digest(manifest) != book['packageSha256']:
            raise ValueError('archived package identity changed')
        paths.append(f'{prefix}/manifest.json')
        paths.extend(f'{prefix}/{relative_path(entry["path"])}' for entry in read(manifest)['files'])
    if len(set(paths)) != len(paths):
        raise ValueError('unexpected fixture file inventory')
    return {name: proof['fileSha256'][name] for name in paths}


def stage(device, root, source, expected, output):
    files = {name: owned(source, name) for name in expected}
    if {name: digest(path) for name, path in files.items()} != expected:
        raise ValueError('archived source bytes do not match their device digests')
    size = sum(path.stat().st_size for path in files.values())
    free = int(device.read('shell', 'df', '-k', '/data/user/0').splitlines()[-1].split()[3])
    if free * 1024 < 5 * size:
        raise ValueError('insufficient device space for sandbox copies')
    hashes = stage_files(device, root, source, files, expected, output.parent)
    device.private('touch', f'{root}/.practice-process-test')
    write(output, dict(root=root, device=device.serial, inputBytes=size,
                       initialFreeKiB=free, fileSha256=hashes))
    print(f'Staged and hashed {len(hashes)} closed source files.')


def export(device, root, expected, output):
    stopped(device)
    device.private('test', '-f', f'{root}/.practice-process-test')
    if device.hashes(root, list(expected)) != expected:
        raise ValueError('the staged source changed during backup')
    # A read-only SQLite connection can leave an empty WAL and its SHM for
    # the staged source. Published copies must always be standalone.
    source_sidecars = {}
    for suffix in ('-wal', '-shm', '-journal'):
        path = f'{root}/support/vocabulary.db{suffix}'
        state = subprocess.run([*device.adb, 'shell', 'run-as', APP, 'test', '-e', path],
                               capture_output=True)
        if state.returncode not in (0, 1) or state.stdout or state.stderr:
            raise ValueError(f'unexpected SQLite sidecar check: {suffix}')
        if state.returncode == 0:
            size = int(device.private('stat', '-c', '%s', path))
            if suffix == '-journal' or (suffix == '-wal' and size != 0):
                raise ValueError(f'unexpected staged source sidecar: {suffix}')
            source_sidecars[suffix] = size
    reports = ['backup-proof.json', 'reopen-proof.json']
    backup, reopened = [json.loads(device.private('cat', f'{root}/{name}')) for name in reports]
    if (backup['pid'] == reopened['pid'] or reopened['backupPid'] != backup['pid']
            or any((r['platform'], r['buildMode']) != ('android', 'profile') for r in (backup, reopened))):
        raise ValueError('expected distinct Android Profile processes')
    backup_dir, restored_dir = map(relative_path, (
        backup['backupDirectory'], backup['restoredDirectory'],
    ))
    if (Path(backup_dir).parent.as_posix(), Path(restored_dir).parent.as_posix()) != ('artifacts', 'artifacts'):
        raise ValueError('unexpected backup or restore directory')
    paths = [*reports, f'{backup_dir}/manifest.json', f'{restored_dir}/restored_from.json']
    databases = [f'{directory}/application.sqlite' for directory in (backup_dir, restored_dir)]
    for database in databases:
        for suffix in ('-wal', '-shm', '-journal'):
            state = subprocess.run([*device.adb, 'shell', 'run-as', APP, 'test', '-e',
                                    f'{root}/{database}{suffix}'], capture_output=True)
            if state.returncode != 1 or state.stdout or state.stderr:
                raise ValueError(f'unexpected SQLite sidecar state: {database}{suffix}')
    paths.extend(databases)
    for directory in (backup_dir, restored_dir):
        paths.extend(f'{directory}/{name}' for name in expected if name.startswith('content/'))
    hashes = device.hashes(root, paths)
    for directory in (backup_dir, restored_dir):
        if any(hashes[f'{directory}/{name}'] != sha
               for name, sha in expected.items() if name.startswith('content/')):
            raise ValueError('backup or restored package file differs from source')
    output.mkdir()
    for offset in range(0, len(paths), 40):
        extract_batch(device, root, paths[offset:offset+40], hashes, output)
    write(output/'android-extraction.json', dict(root=root, device=device.serial, fileSha256=hashes,
                                                stagedSourceSidecars=source_sidecars))
    print(f'Exported and hashed {len(hashes)} closed device files.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('stage', 'export'))
    for key in ('adb', 'source', 'fixture', 'out'):
        parser.add_argument(f'--{key}', type=Path, required=True)
    for key in ('serial', 'avd', 'run-id'):
        parser.add_argument(f'--{key}', required=True)
    args = parser.parse_args()
    root = scope(args.run_id)
    source = args.source.resolve(strict=True)
    expected = fixture_files(source, args.fixture.resolve(strict=True))
    device = Device(args.adb, args.serial, args.avd)
    if args.action == 'stage':
        stage(device, root, source, expected, args.out)
    else:
        export(device, root, expected, args.out)


if __name__ == '__main__':
    main()

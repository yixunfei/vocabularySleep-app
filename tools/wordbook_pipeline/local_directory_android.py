"""Transfer and independently inventory an offline directory on a dedicated Android AVD."""

import argparse
import json
import subprocess
from pathlib import Path

from inventory import digest
from local_capacity_android import (
    Device, extract_batch, relative_path, scope, stage_files, stopped, write,
)
from verify_local_directory import installation_samples, inventory, owned, read


def package_members(book, package):
    return {'manifest.json': book['packageSha256'],
            **{relative_path(entry['path']): entry['sha256']
               for entry in read(owned(package, 'manifest.json'))['files']}}


def database_sidecars(device, root, database):
    sidecars = {}
    for suffix in ('-wal', '-shm', '-journal'):
        path = f'{database}{suffix}'
        check = subprocess.run([*device.adb, 'shell', 'run-as', device.package,
                                'test', '-e', f'{root}/{path}'],
                               capture_output=True)
        if check.returncode not in (0, 1) or check.stdout or check.stderr:
            raise ValueError(f'Android sidecar check failed: {path}')
        if check.returncode == 0:
            sidecars[suffix] = int(device.private('stat', '-c', '%s', f'{root}/{path}'))
    return sidecars


def root_aliases(device, root):
    alternate = '/data/data' + root.removeprefix('/data/user/0')
    identities = {path: device.private('stat', '-c', '%d:%i', path) for path in (root, alternate)}
    if len(set(identities.values())) != 1:
        raise ValueError('Android private path aliases refer to different directories')
    return identities


def stage(device, root, fixture, expected_digest, packages, output):
    files = {'catalog.json': fixture}
    expected = {'catalog.json': expected_digest}
    for book, package in packages.values():
        folder = relative_path(book['package'])
        members = {f'{folder}/{name}': sha for name, sha in package_members(book, package).items()}
        expected.update(members)
        files.update({name: owned(fixture.parent, name) for name in members})
    actual = stage_files(device, root, fixture.parent, files, expected, output.parent)
    write(output, dict(device=device.serial, root=root, fixtureSha256=expected_digest,
                       files=len(actual), fileSha256=actual))
    print(f'Verified {len(actual)} staged files on {device.serial}.')


def extract(device, root, fixture_sha, packages, output, reviewed=()):
    stopped(device)
    names = ['offline-directory-install.json', 'offline-directory-reopen.json', 'support/vocabulary.db']
    report = json.loads(device.private('cat', f'{root}/{names[1]}'))
    if (report['platform'], report['phase'], report['catalogSha256'], report['localPackages']) != (
            'android', 'reopen', fixture_sha, len(packages)):
        raise ValueError('unexpected directory reopen proof')
    for suffix in ('-wal', '-shm', '-journal'):
        check = subprocess.run([*device.adb, 'shell', 'run-as', device.package, 'test', '-e',
                                f'{root}/support/vocabulary.db{suffix}'], capture_output=True)
        if check.returncode != 1 or check.stdout or check.stderr:
            raise ValueError(f'application database sidecar check failed: {suffix}')
    installed = installation_samples(packages, reviewed)
    directories = set(device.private('ls', '-1', f'{root}/content/versions').splitlines())
    if directories != {book['bookId'] for book, _ in installed}:
        raise ValueError('unexpected device version directories')
    for book, package in installed:
        book_id = relative_path(book['bookId'])
        version = relative_path(book['packageSha256'])
        prefix = f'content/versions/{book_id}/{version}'
        names.extend(f'{prefix}/{relative_path(path.name)}' for path in sorted(package.iterdir()))
    expected = device.hashes(root, names)
    output.mkdir()
    extract_batch(device, root, names, expected, output)
    write(output/'android-extraction.json', dict(device=device.serial, root=root,
                  fixtureSha256=fixture_sha, fileSha256=expected))
    print(f'Archived and hashed {len(names)} closed directory artifacts.')


def extract_backup(device, root, fixture_sha, packages, output):
    stopped(device)
    phases = ('install', 'backup', 'reopen')
    names = [f'directory-{phase}.json' for phase in phases]
    reports = [json.loads(device.private('cat', f'{root}/{name}')) for name in names]
    for phase, report in zip(phases, reports, strict=True):
        if (report['phase'], report['platform'], report['buildMode'], report['catalogSha256']) != (
                phase, 'android', 'profile', fixture_sha):
            raise ValueError(f'unexpected Android directory backup phase: {phase}')
    install, backup, reopen = reports
    if (len(packages) != 967 or install['books'] != 967 or backup['books'] != 967 or
            len(reopen['details']) != 967 or len({report['pid'] for report in reports}) != 3 or
            backup['installPid'] != install['pid'] or reopen['backupPid'] != backup['pid']):
        raise ValueError('incomplete Android install, backup and reopen matrix')
    backup_root = relative_path(backup['backupDirectory'])
    restored_root = relative_path(backup['restoredDirectory'])
    if (backup_root == restored_root or Path(backup_root).parent.as_posix() != 'artifacts' or
            Path(restored_root).parent.as_posix() != 'artifacts'):
        raise ValueError('unowned Android directory backup output')
    roles = dict(source='content', backup=f'{backup_root}/content', restored=f'{restored_root}/content')
    package_hashes = {}
    inputs = {'catalog.json': fixture_sha}
    for book_id, (book, package) in packages.items():
        package_id = book['packageSha256']
        folder = relative_path(book['package'])
        members = package_members(book, package)
        for name, sha in members.items():
            inputs[f'{folder}/{name}'] = sha
            for content in roles.values():
                package_hashes[f'{content}/versions/{book_id}/{package_id}/{name}'] = sha
    if device.hashes(root, list(inputs)) != inputs:
        raise ValueError('Android input directory byte inventory changed')
    for content in roles.values():
        version_root = f'{root}/{content}/versions'
        observed = set(device.private('find', version_root, '-type', 'f').splitlines())
        planned = {f'{root}/{path}' for path in package_hashes if path.startswith(content + '/')}
        if observed != planned or device.private('find', version_root, '-type', 'l'):
            raise ValueError(f'Android installed package inventory differs: {content}')
    source = 'support/vocabulary.db'
    databases = (source, f'{backup_root}/application.sqlite', f'{restored_root}/application.sqlite')
    names.extend(('installs.jsonl', f'{backup_root}/manifest.json', f'{restored_root}/restored_from.json', *databases))
    source_sidecars = {}
    for database in databases:
        for suffix, size in database_sidecars(device, root, database).items():
            if database != source or suffix == '-journal' or (suffix == '-wal' and size != 0):
                raise ValueError(f'uncheckpointed or unsealed Android database: {database}{suffix}')
            source_sidecars[suffix] = size
            names.append(f'{database}{suffix}')
    metadata = device.hashes(root, names)
    if metadata[databases[1]] != backup['backupDatabaseSha256']:
        raise ValueError('Android backup database differs from native result')
    expected = {**metadata, **package_hashes}
    identities = root_aliases(device, root)
    output.mkdir()
    files = list(expected)
    for start in range(0, len(files), 60):
        extract_batch(device, root, files[start:start + 60], expected, output)
    write(output/'android-extraction.json', dict(device=device.serial, root=root,
          rootAliases=identities,
          bootId=device.read('shell', 'cat', '/proc/sys/kernel/random/boot_id'),
          fixtureSha256=fixture_sha, inputFiles=len(inputs), stagedUnchanged=True,
          packageFilesPerCopy=len(package_hashes)//3, sourceSidecarBytes=source_sidecars, fileSha256=expected))
    print(f'Archived {len(files)} closed Android database, report and package files.')


def extract_restore(device, root, baseline_root, fixture_sha, packages, output):
    stopped(device)
    phases = ('restore-only', 'reopen-restore-only')
    names = [f'directory-{phase}.json' for phase in phases]
    reports = [json.loads(device.private('cat', f'{root}/{name}')) for name in names]
    for phase, report in zip(phases, reports, strict=True):
        if (report['phase'], report['platform'], report['buildMode'], report['catalogSha256']) != (
                phase, 'android', 'profile', fixture_sha):
            raise ValueError(f'unexpected Android restore phase: {phase}')
    restore, reopen = reports
    if (restore['books'] != len(reopen['details']) or restore['books'] != len(packages) or
            restore['pid'] != reopen['backupPid'] or restore['pid'] == reopen['pid']):
        raise ValueError('Android restore and reopen scope differs')
    prior_report = 'directory-backup.json'
    prior = json.loads(device.private('cat', f'{baseline_root}/{prior_report}'))
    baseline = relative_path(prior['backupDirectory'])
    destination = relative_path(restore['restoredDirectory'])
    if root == baseline_root or any(Path(path).parent.as_posix() != 'artifacts'
                                    for path in (baseline, destination)):
        raise ValueError('unowned Android source or restore output')
    source_db, restored_db = (f'{path}/application.sqlite' for path in (baseline, destination))
    if database_sidecars(device, baseline_root, source_db) or database_sidecars(device, root, restored_db):
        raise ValueError('restore archive requires standalone databases')
    source_hashes = device.hashes(baseline_root, [prior_report, 'catalog.json', source_db])
    if (source_hashes[source_db] != restore['backupDatabaseSha256'] or
            source_hashes[source_db] != prior['backupDatabaseSha256'] or
            source_hashes['catalog.json'] != fixture_sha):
        raise ValueError('Android original backup or catalog changed')

    versions = f'{destination}/content/versions'
    package_hashes = {f"{versions}/{book_id}/{book['packageSha256']}/{name}": sha
                      for book_id, (book, package) in packages.items()
                      for name, sha in package_members(book, package).items()}
    observed = set(device.private('find', f'{root}/{versions}', '-type', 'f').splitlines())
    if observed != {f'{root}/{path}' for path in package_hashes} or device.private(
            'find', f'{root}/{versions}', '-type', 'l'):
        raise ValueError('restored Android package inventory differs')
    names.extend((restored_db, f'{destination}/restored_from.json'))
    expected = {**device.hashes(root, names), **package_hashes}
    if expected[restored_db] != restore['restoredDatabaseSha256']:
        raise ValueError('restored Android database digest differs')
    output.mkdir()
    files = list(expected)
    for start in range(0, len(files), 60):
        extract_batch(device, root, files[start:start + 60], expected, output)
    write(output/'android-extraction.json', dict(device=device.serial, root=root,
          rootAliases=root_aliases(device, root), baselineRoot=baseline_root, sourceSha256=source_hashes,
          bootId=device.read('shell', 'cat', '/proc/sys/kernel/random/boot_id'),
          fixtureSha256=fixture_sha, fileSha256=expected))
    print(f'Archived and hashed {len(files)} closed Android restore artifacts.')


def main():
    if not __debug__:
        raise RuntimeError('run verification with Python assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('operation', choices=('stage', 'extract', 'extract-backup', 'extract-restore'))
    parser.add_argument('--adb', required=True, type=Path)
    parser.add_argument('--serial', required=True)
    parser.add_argument('--avd', required=True)
    parser.add_argument('--run-id', required=True)
    parser.add_argument('--baseline-run-id')
    parser.add_argument('--catalog', required=True, type=Path)
    parser.add_argument('--sha256', required=True)
    parser.add_argument('--out', required=True, type=Path)
    args = parser.parse_args()
    root = scope(args.run_id)
    fixture = args.catalog.resolve(strict=True)
    catalog, packages, _ = inventory(fixture, args.sha256)
    device = Device(args.adb, args.serial, args.avd)
    if args.operation == 'stage':
        stage(device, root, fixture, args.sha256, packages, args.out)
    elif args.operation == 'extract':
        device.private('test', '-f', f'{root}/.practice-process-test')
        extract(device, root, args.sha256, packages, args.out, catalog.get('reviewedGlosses', ()))
    elif args.operation == 'extract-restore':
        if args.baseline_run_id is None:
            parser.error('extract-restore requires --baseline-run-id')
        baseline = scope(args.baseline_run_id)
        device.private('test', '-f', f'{root}/.practice-process-test')
        device.private('test', '-f', f'{baseline}/.practice-process-test')
        extract_restore(device, root, baseline, args.sha256, packages, args.out)
    else:
        device.private('test', '-f', f'{root}/.practice-process-test')
        extract_backup(device, root, args.sha256, packages, args.out)


if __name__ == '__main__':
    main()

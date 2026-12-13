"""Stage and archive the local capacity fixture on a dedicated offline AVD."""

import argparse
import json
import re
import shutil
import subprocess
import tarfile
import tempfile
import uuid
from pathlib import Path, PurePosixPath

from inventory import digest
from verify_local_capacity import eligible_books

APP = 'group.zn.xianyushengxi'
PRIVATE = f'/data/user/0/{APP}/files/lexicon-runtime'


class Device:
    def __init__(self, executable, serial, avd, *, package=APP):
        if not re.fullmatch(r'emulator-\d+', serial):
            raise ValueError('a dedicated emulator serial is required')
        self.adb = [str(executable), '-s', serial]
        self.serial = serial
        self.package = package
        if (self.read('emu', 'avd', 'name').splitlines()[0] != avd or
                self.read('shell', 'getprop', 'ro.kernel.qemu') != '1' or
                self.read('shell', 'getprop', 'sys.boot_completed') != '1'):
            raise ValueError('expected a booted and named emulator')
        for setting, value in [('airplane_mode_on', '1'), ('wifi_on', '0'), ('mobile_data', '0')]:
            if self.read('shell', 'settings', 'get', 'global', setting) != value:
                raise ValueError('emulator must be offline')

    def read(self, *args):
        return subprocess.check_output([*self.adb, *args]).decode('utf-8').strip()

    def private(self, *args):
        return self.read('shell', 'run-as', self.package, *args)

    def hashes(self, root, paths):
        hashes = {}
        for start in range(0, len(paths), 60):
            lines = self.private('sha256sum', *(f'{root}/{p}' for p in paths[start:start+60]))
            for line in lines.splitlines():
                value, remote = line.split(maxsplit=1)
                if not remote.startswith(root+'/') or not re.fullmatch(r'[0-9a-f]{64}', value):
                    raise ValueError(f'unexpected device digest line: {line}')
                hashes[remote.removeprefix(root+'/')] = value
        if set(paths) != hashes.keys():
            raise ValueError('device digest inventory does not match requested paths')
        return hashes


def scope(run_id):
    if not re.fullmatch(r'[a-z0-9]{1,24}', run_id):
        raise ValueError('invalid isolated run ID')
    return f'{PRIVATE}/{run_id}'


def relative_path(name):
    path = PurePosixPath(name)
    if (not path.parts or path.is_absolute() or '..' in path.parts or
            not re.fullmatch(r'[a-zA-Z0-9_./-]+', name)):
        raise ValueError(f'invalid artifact path: {name!r}')
    return path.as_posix()


def package_files(fixture, row):
    root = fixture.parent / relative_path(row['package'])
    manifest = root/'manifest.json'
    files = json.loads(manifest.read_bytes())['files']
    return ['manifest.json', *(relative_path(file['path']) for file in files)]


def stage(device, root, fixture, rows, output):
    files = {'fixture.json': fixture}
    for row in rows:
        raw = relative_path(row['source'])
        package = relative_path(row['package'])
        files[raw] = fixture.parent/raw
        for name in package_files(fixture, row):
            relative = f'{package}/{name}'
            files[relative] = fixture.parent/relative
    expected = {name: digest(path) for name, path in files.items()}
    for row in rows:
        if (expected[row['source']] != row['sourceSha256'] or
                expected[f"{row['package']}/manifest.json"] != row['packageSha256']):
            raise ValueError(f"fixture payload changed for {row['name']}")
    actual = stage_files(device, root, fixture.parent, files, expected, output.parent)
    write(output, dict(device=device.serial, root=root, fixtureSha256=expected['fixture.json'],
                       fileSha256=actual, bytes=sum(path.stat().st_size for path in files.values())))
    print(f'Verified {len(files)} staged files on {device.serial}.')


def stage_files(device, root, source, files, expected, spool_directory):
    directories = sorted({parent.as_posix() for name in files for parent in PurePosixPath(name).parents
                          if parent.parts})
    # Windows adb shell can truncate binary stdin. Send a regular archive.
    with tempfile.NamedTemporaryFile(prefix='lexicon-stage-', suffix='.tar', dir=spool_directory,
                                     delete=False) as scratch:
        spool = Path(scratch.name)
    try:
        with tarfile.open(spool, mode='w', format=tarfile.USTAR_FORMAT) as archive:
            for name in directories:
                archive.add(source/name, arcname=name, recursive=False)
            for name, path in files.items():
                archive.add(path, arcname=name, recursive=False)
        device.private('mkdir', root)
        remote_spool = f'/data/local/tmp/lexicon-capacity-{uuid.uuid4().hex}.tar'
        try:
            device.read('push', str(spool), remote_spool)
            device.private('tar', '-xf', remote_spool, '-C', root)
        finally:
            device.read('shell', 'rm', '-f', remote_spool)
    finally:
        spool.unlink(missing_ok=True)
    actual = device.hashes(root, list(files))
    if actual != expected:
        raise ValueError('device fixture differs from the host byte inventory')
    return actual


def stopped(device):
    status = subprocess.run([*device.adb, 'shell', 'pidof', device.package], capture_output=True)
    if status.returncode != 1 or status.stdout.strip():
        raise ValueError('the app must be stopped before collecting evidence')


def extract_batch(device, root, paths, expected, output):
    received = set()
    allowed = set(paths)
    args = [*device.adb, 'exec-out', 'run-as', device.package, 'tar', '-cf', '-', '-C', root, *paths]
    with subprocess.Popen(args, stdout=subprocess.PIPE) as process:
        with tarfile.open(fileobj=process.stdout, mode='r|*') as archive:
            for member in archive:
                name = relative_path(member.name)
                if not member.isfile() or name not in allowed or name in received:
                    raise ValueError(f'unexpected device archive member: {name}')
                target = output/name
                target.parent.mkdir(parents=True, exist_ok=True)
                with archive.extractfile(member) as data, target.open('xb') as file:
                    shutil.copyfileobj(data, file, length=1<<20)
                if digest(target) != expected[name]:
                    raise ValueError(f'archived copy differs from device digest: {name}')
                received.add(name)
        process.stdout.read()
        if process.wait() or received != allowed:
            raise ValueError('device archive transfer incomplete')


def extract(device, root, fixture, rows, mode, output, logs):
    stopped(device)
    boot_id = str(uuid.UUID(device.read('shell', 'cat', '/proc/sys/kernel/random/boot_id')))
    report = json.loads(device.private('cat', f'{root}/local-capacity-reopen.json'))
    if (report['platform'] != 'android' or report['mode'] != mode or report['phase'] != 'reopen' or
            report['fixtureSha256'] != digest(fixture) or report['practice']['cursor'] != 2):
        raise ValueError('unexpected device reopen proof')
    paths = ['local-capacity-install.json', 'local-capacity-reopen.json',
             'local-capacity-import.jsonl', 'support/vocabulary.db']
    paths.extend(relative_path(name) for name in report['backup']['fileBytes'])
    if mode == 'canonical':
        paths.append('lexicon-runtime.sqlite')
        for row in rows:
            version = relative_path(f"content/versions/{row['bookId']}/{row['packageSha256']}")
            paths.extend(f'{version}/{file}' for file in package_files(fixture, row))
    if len(paths) != len(set(paths)):
        raise ValueError('duplicate artifact path in device evidence')
    for suffix in ('-wal', '-shm', '-journal'):
        state = subprocess.run([*device.adb, 'shell', 'run-as', device.package, 'test', '-e',
                                f'{root}/support/vocabulary.db{suffix}'])
        if state.returncode != 1:
            raise ValueError(f'application database is not closed or sidecar check failed: {suffix}')
    expected = device.hashes(root, paths)
    output.mkdir()
    for start in range(0, len(paths), 60):
        extract_batch(device, root, paths[start:start+60], expected, output)
    for phase in ('install', 'reopen'):
        shutil.copyfile(logs/f'{phase}.log', output/f'{phase}.log')
        recovered = logs/f'{phase}-native-case.json'
        if recovered.is_file():
            shutil.copyfile(recovered, output/recovered.name)
    safety = []
    for name in device.private('ls', '-1', f'{root}/support/backups').splitlines():
        if name.startswith('vocabulary_before_practice_ledger_') and name.endswith('.db'):
            size = int(device.private('stat', '-c', '%s', f'{root}/support/backups/{relative_path(name)}'))
            safety.append(dict(name=name, bytes=size))
    write(output/'android-extraction.json', dict(mode=mode, device=device.serial, root=root,
                  bootId=boot_id, fixtureSha256=report['fixtureSha256'], fileSha256=expected,
                  startupSafetyBackups=safety))
    print(f'Archived and hashed {len(paths)} closed {mode} artifacts.')


def write(path, content):
    with path.open('x', encoding='utf-8', newline='\n') as file:
        file.write(json.dumps(content, ensure_ascii=False, sort_keys=True, indent=2)+'\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('operation', choices=('stage', 'extract'))
    parser.add_argument('--adb', required=True, type=Path)
    parser.add_argument('--serial', required=True)
    parser.add_argument('--avd', required=True)
    parser.add_argument('--run-id', required=True)
    parser.add_argument('--fixture', required=True, type=Path)
    parser.add_argument('--fixture-sha256', required=True)
    parser.add_argument('--out', required=True, type=Path)
    parser.add_argument('--mode', choices=('legacy', 'canonical'))
    parser.add_argument('--logs', type=Path)
    args = parser.parse_args()
    root = scope(args.run_id)
    fixture = args.fixture.resolve(strict=True)
    if digest(fixture) != args.fixture_sha256:
        raise ValueError('unexpected fixture digest')
    data = json.loads(fixture.read_bytes())
    rows = eligible_books(data)
    device = Device(args.adb, args.serial, args.avd)
    if args.operation == 'stage':
        stage(device, root, fixture, rows, args.out)
    else:
        if not args.mode or not args.logs:
            parser.error('extract requires --mode and --logs')
        device.private('test', '-f', f'{root}/.practice-process-test')
        extract(device, root, fixture, rows, args.mode, args.out, args.logs)


if __name__ == '__main__':
    main()

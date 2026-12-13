"""Run the same-source 50k question-type probe in two offline Android processes."""

import argparse
import subprocess
from pathlib import Path

from inventory import digest
from local_capacity_android import APP, PRIVATE, Device, extract_batch, scope, stage_files, stopped, write
from local_directory_android import database_sidecars
from run_android_lexicon_package_media import package
from run_lexicon_directory_update_recovery import REPO, stop_test_tree
from verify_local_capacity import read
from verify_projected_real50k import PACKAGE_SHA


RUN_ID = 'real50ktypes'


def run_phase(device, target, args, phase):
    device.private('sh', '-c', f"'printf %s {phase} > {target}/question-types-phase'")
    command = [str(args.flutter), 'drive', '--profile', '--no-pub', '--keep-app-running',
               '--timeout=900', '-d', args.device,
               '--target', 'integration_test/lexicon_real50k_question_types_test.dart',
               '--driver', 'test_driver/lexicon_android_acceptance.dart',
               '--use-application-binary', str(args.apk)]
    log_path = args.out/f'{phase}.log'
    with log_path.open('x', encoding='utf-8') as log:
        process = subprocess.Popen(command, cwd=REPO, stdout=log, stderr=subprocess.STDOUT,
                                   creationflags=subprocess.CREATE_NO_WINDOW)
        try:
            if process.wait(timeout=890) != 0:
                raise RuntimeError(f'Android {phase} failed. See {log_path}')
            assert 'All tests passed.' in log_path.read_text(encoding='utf-8')
        finally:
            stop_test_tree(process)
            device.read('shell', 'am', 'force-stop', APP)
    stopped(device)


def run(args, device):
    target = scope(RUN_ID)
    descriptor = read(args.environment)
    env = {name: device.read('shell', *command) for name, command in (
        ('bootId', ('cat', '/proc/sys/kernel/random/boot_id')),
        ('abi', ('getprop', 'ro.product.cpu.abi')),
        ('api', ('getprop', 'ro.build.version.sdk')),
    )}
    assert descriptor['readOnly'] is True and (descriptor['serial'], descriptor['avd']) == (args.device, args.avd)
    assert all(value == descriptor[key] for key, value in env.items())
    stopped(device)
    book, members = package(args.package)
    assert members['manifest.json'] == PACKAGE_SHA
    installed = f'content/versions/{book}/{PACKAGE_SHA}'
    probe = read(args.environment.with_name('probe-sha256.json'))
    args.out.mkdir()
    device.read('shell', 'wm', 'size', '750x1334')
    device.read('shell', 'wm', 'density', '320')
    env['displaySize'] = device.read('shell', 'wm', 'size')
    env['density'] = device.read('shell', 'wm', 'density')
    device.private('mkdir', '-p', PRIVATE)
    assert device.private('sh', '-c', f"'test ! -e {target} && echo absent'") == 'absent'
    device.private('mkdir', target)
    device.private('touch', f'{target}/.practice-process-test')
    source = {name: args.package/name for name in members}
    staged = stage_files(device, f'{target}/package', args.package, source, members, args.out)
    for phase in ('install', 'reopen'):
        run_phase(device, target, args, phase)
        print(f'Android {phase} passed', flush=True)

    databases = ('support/vocabulary.db', 'lexicon-runtime.sqlite')
    assert not any(database_sidecars(device, target, filename) for filename in databases)
    files = [*databases, 'question-types-install.json', 'question-types-reopen.json',
             *(f'{installed}/{name}' for name in members)]
    captured = device.hashes(target, files)
    assert all(captured[f'{installed}/{name}'] == sha for name, sha in staged.items())
    root = args.out/'runtime'
    root.mkdir()
    extract_batch(device, target, files, captured, root)
    write(args.out/'transport.json', dict(offlineEmulator=True, apkSha256=digest(args.apk),
          closedFilesSha256=captured, stagedFilesSha256=staged, environment=env,
          environmentEvidenceSha256=digest(args.environment), probe=probe))
    print(f'Android archived {len(captured)} closed files.', flush=True)


def main():
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('adb', 'flutter', 'apk', 'package', 'out', 'environment'):
        parser.add_argument(f'--{key}', type=lambda value: Path(value).resolve(), required=True)
    for key in ('device', 'avd'):
        parser.add_argument(f'--{key}', required=True)
    args = parser.parse_args()
    run(args, Device(args.adb, args.device, args.avd))


if __name__ == '__main__':
    main()

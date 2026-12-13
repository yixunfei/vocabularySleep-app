"""Prepare an isolated ARM64 reader fixture and check or stage it on a named physical device."""

import argparse
import json
import os
import re
import shlex
import sqlite3
import subprocess
import uuid
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path
from zipfile import BadZipFile

from android_reading_acceptance_bundle import ABI, APK, APP, DATABASE, build_kit, inspect_apk, read_kit


DB_PATH = f'files/{DATABASE}'
SIDECARS = tuple(DB_PATH + suffix for suffix in ('-wal', '-shm', '-journal'))


class PhysicalDevice:
    def __init__(self, adb, serial):
        if not re.fullmatch(r'[a-zA-Z0-9_.:-]+', serial) or serial.startswith('emulator-'):
            raise ValueError('Select the exact serial of an authorized physical Android device.')
        self.adb = str(adb)
        self.serial = serial

    def _run(self, *args):
        return subprocess.run([self.adb, *args], capture_output=True, text=True,
                              encoding='utf-8', errors='replace', timeout=120)

    def run(self, *args):
        return self._run('-s', self.serial, *args)

    def read(self, *args):
        result = self.run(*args)
        if result.returncode:
            raise ValueError(result.stderr.strip() or result.stdout.strip() or f'ADB {args[0]} failed.')
        return result.stdout.strip()

    def private(self, user, *args):
        return self.read('shell', 'run-as', APP, '--user', str(user), *args)

    def identity(self):
        text = self.read('shell', 'am', 'get-current-user')
        if not re.fullmatch(r'\d+', text):
            raise ValueError('The current Android user is unavailable.')
        boot = str(uuid.UUID(self.read('shell', 'cat', '/proc/sys/kernel/random/boot_id')))
        return boot, int(text)

    def inspect(self):
        devices = self._run('devices', '-l')
        if devices.returncode:
            raise ValueError('Could not read the ADB device list.')
        entries = [line.split() for line in devices.stdout.splitlines()]
        if not any(len(line) > 1 and line[:2] == [self.serial, 'device'] for line in entries):
            raise ValueError('The requested serial is absent or has not authorized ADB.')
        def prop(name):
            return self.read('shell', 'getprop', name)

        hardware = prop('ro.hardware')
        kernel = self.read('shell', 'uname', '-m')
        abis = prop('ro.product.cpu.abilist').split(',')
        if (prop('ro.kernel.qemu') == '1' or prop('ro.boot.qemu') == '1' or
                hardware in {'goldfish', 'ranchu'} or kernel != 'aarch64' or ABI not in abis):
            raise ValueError('An ARM64 Android physical device is required.')
        if prop('sys.boot_completed') != '1':
            raise ValueError('Wait for the selected Android device to finish booting.')
        boot, user = self.identity()
        def setting(namespace, key):
            return self.read('shell', 'settings', '--user', str(user), 'get', namespace, key)

        connectivity = self.read('shell', 'dumpsys', 'connectivity')
        default = re.search(r'^\s*Active default network:\s*(\S+)', connectivity, re.MULTILINE)
        return {
            'serial': self.serial, 'bootId': boot, 'user': user, 'hardware': hardware,
            'kernel': kernel, 'abis': abis, 'model': prop('ro.product.model'),
            'android': prop('ro.build.version.release'), 'sdk': prop('ro.build.version.sdk'),
            'display': self.read('shell', 'wm', 'size'),
            'density': self.read('shell', 'wm', 'density'),
            'fontScale': setting('system', 'font_scale'),
            'defaultInputMethod': setting('secure', 'default_input_method'),
            'accessibilityServices': setting('secure', 'enabled_accessibility_services'),
            'ttsEngine': setting('secure', 'tts_default_synth'),
            'airplane': setting('global', 'airplane_mode_on'),
            'wifi': setting('global', 'wifi_on'),
            'mobileData': setting('global', 'mobile_data'),
            'defaultNetwork': default.group(1).lower() if default else None,
            'acceptancePackageInstalled': self.package_path(user) is not None,
        }

    def package_path(self, user):
        result = self.run('shell', 'pm', 'path', '--user', str(user), APP)
        lines = result.stdout.strip().splitlines()
        if result.returncode in (0, 1) and not lines and not result.stderr.strip():
            return None
        if (result.returncode or len(lines) != 1 or
                not re.fullmatch(r'package:/data/app/[a-zA-Z0-9._~/=+-]+/base\.apk', lines[0])):
            raise ValueError('The installed acceptance package must be a readable standalone APK.')
        return lines[0].removeprefix('package:')

    def exists(self, user, path):
        result = self.run('shell', 'run-as', APP, '--user', str(user), 'test', '-e', path)
        if result.returncode not in (0, 1) or result.stderr.strip() or result.stdout.strip():
            raise ValueError('Could not inspect the isolated Android application directory.')
        return result.returncode == 0

    def assert_stopped(self):
        result = self.run('shell', 'pidof', APP)
        if result.returncode != 1 or result.stdout.strip() or result.stderr.strip():
            raise ValueError('Close the isolated reading application before staging its fixture.')


def _require_digest(output, expected, label):
    fields = output.split()
    if len(fields) != 2 or fields[0] != expected:
        raise ValueError(f'{label} does not match the verified SHA-256.')


@contextmanager
def _uploaded(device, path, expected, extension):
    remote = f'/data/local/tmp/reading-acceptance-{uuid.uuid4().hex}{extension}'
    try:
        device.read('push', str(path), remote)
        _require_digest(device.read('shell', 'sha256sum', remote), expected, 'Transferred file')
        yield remote
    finally:
        device.read('shell', 'rm', '-f', remote)


def _assert_same_boot(device, state):
    if device.identity() != (state['bootId'], state['user']):
        raise ValueError('The selected Android boot or active user changed during staging.')


def _assert_offline(state):
    if ((state['airplane'], state['wifi']) != ('1', '0') or
            state['defaultNetwork'] not in ('none', 'null')):
        raise ValueError('Use an offline device for the isolated reading acceptance run.')


def stage(device, kit, receipt, tools):
    apk = kit / APK
    if inspect_apk(apk, tools) != receipt['apk']:
        raise ValueError('The kit APK does not match its signed application and architecture record.')
    before = device.inspect()
    _assert_offline(before)
    user = before['user']
    apk_sha = receipt['apk']['apkSha256']
    database_sha = receipt['fixture']['fixtureSha256']

    package = device.package_path(user)
    installed = package is None
    if installed:
        with _uploaded(device, apk, apk_sha, '.apk') as remote:
            _assert_same_boot(device, before)
            text = device.read('shell', 'pm', 'install', '-R', '--user', str(user), remote)
            if 'Success' not in text.splitlines():
                raise ValueError('Installation did not report success.')
        package = device.package_path(user)
    if package is None:
        raise ValueError('The installed acceptance package could not be located.')
    _require_digest(device.private(user, 'sha256sum', shlex.quote(package)), apk_sha, 'Installed APK')
    device.assert_stopped()
    _assert_same_boot(device, before)

    if any(device.exists(user, path) for path in SIDECARS):
        raise ValueError('The isolated database already has a journal or an active SQLite sidecar.')
    existing = device.exists(user, DB_PATH)
    if not existing:
        with _uploaded(device, kit / DATABASE, database_sha, '.db') as remote:
            _assert_same_boot(device, before)
            device.assert_stopped()
            pending = f'files/.reading-stage-{uuid.uuid4().hex}.db'
            program = (
                f'umask 077; mkdir -p files && cp {remote} {pending} '
                f'&& measured=$(sha256sum {pending}) && test "${{measured%% *}}" = {database_sha} '
                f'&& test ! -e {DB_PATH} && test ! -L {DB_PATH} && ln {pending} {DB_PATH}; '
                f'code=$?; rm -f {pending}; exit "$code"'
            )
            device.private(user, 'sh', '-c', shlex.quote(program))
    _require_digest(device.private(user, 'sha256sum', DB_PATH), database_sha, 'Device reading fixture')
    after = device.inspect()
    if (after['bootId'], after['user']) != (before['bootId'], user):
        raise ValueError('The selected Android boot or active user changed during staging.')
    _assert_offline(after)
    return {'device': after, 'applicationId': APP, 'apkSha256': apk_sha,
            'fixtureSha256': database_sha, 'installedNewPackage': installed,
            'wroteNewFixture': not existing, 'dataPath': DB_PATH,
            'stagedAt': datetime.now(timezone.utc).isoformat()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest='mode', required=True)
    prepare = modes.add_parser('prepare', help='Archive the APK and verified reading fixture locally')
    for key in ('apk', 'build-record', 'source', 'catalog', 'out'):
        prepare.add_argument(f'--{key}', type=lambda value: Path(value).resolve(), required=True)
    for mode in ('inspect', 'stage'):
        action = modes.add_parser(mode, help='Read device state' if mode == 'inspect'
                                  else 'Install and stage the isolated package')
        action.add_argument('--kit', type=lambda value: Path(value).resolve(), required=True)
        action.add_argument('--adb', type=Path, required=True)
        action.add_argument('--serial', required=True)
    for mode in ('prepare', 'stage'):
        modes.choices[mode].add_argument('--sdk', type=Path, default=os.environ.get('ANDROID_SDK_ROOT'))
    args = parser.parse_args()
    try:
        if args.mode in ('prepare', 'stage'):
            if args.sdk is None:
                raise ValueError('Set ANDROID_SDK_ROOT or pass --sdk.')
            tools = args.sdk / 'build-tools/36.0.0'
        if args.mode == 'prepare':
            result = build_kit(args.apk, args.build_record, args.source, args.catalog, tools, args.out)
        else:
            receipt = read_kit(args.kit)
            device = PhysicalDevice(args.adb, args.serial)
            result = (device.inspect() if args.mode == 'inspect'
                      else stage(device, args.kit, receipt, tools))
        print(json.dumps(result, ensure_ascii=False, indent=2))
    except (KeyError, ValueError, OSError, sqlite3.Error, BadZipFile, subprocess.SubprocessError) as error:
        parser.exit(1, f'{error}\n')


if __name__ == '__main__':
    main()

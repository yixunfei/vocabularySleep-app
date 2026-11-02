"""Exercise actual Android app processes on a dedicated, isolated emulator."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import time
import uuid
import zipfile
from urllib.parse import urlsplit, urlunsplit


REPO = Path(__file__).resolve().parent.parent
PACKAGE = 'group.zn.xianyushengxi'
TARGET = 'integration_test/practice_process_recovery_test.dart'
REMOTE_BASE = f'/data/user/0/{PACKAGE}/files/learning-practice-process'
NO_WINDOW = subprocess.CREATE_NO_WINDOW if os.name == 'nt' else 0


def forwarded_vm_uri(value, port):
    """Retain the VM authentication path, but accept only local WS endpoints."""
    endpoint = urlsplit(value)
    if (endpoint.scheme != 'ws' or endpoint.hostname not in {'127.0.0.1', 'localhost', '::1'}
            or endpoint.username is not None or endpoint.password is not None
            or endpoint.port is None or not 1 <= endpoint.port <= 65535
            or not str(port).isascii() or not str(port).isdecimal()
            or not 1 <= int(port) <= 65535):
        raise ValueError('Expected a local VM endpoint and a valid forwarded port')
    return urlunsplit(('ws', f'127.0.0.1:{int(port)}', endpoint.path, endpoint.query, endpoint.fragment))


def device_vm_uri(log):
    matches = re.findall(r'The Dart VM service is listening on (http://[^\s]+)', log)
    if len(set(matches)) != 1:
        raise ValueError('Expected one raw VM endpoint from the marked Android PID')
    endpoint = urlsplit(matches[0])
    uri = urlunsplit(('ws', endpoint.netloc, endpoint.path.rstrip('/') + '/ws', '', ''))
    forwarded_vm_uri(uri, 1)
    return uri


class AndroidRun:
    def __init__(self, args):
        if not re.fullmatch(r'emulator-\d+', args.device):
            raise ValueError('A dedicated emulator serial is required')
        self.device = args.device
        self.avd = args.avd
        self.fault = getattr(args, 'fault', None)
        self.scenario = getattr(args, 'scenario', None)
        self.run_id = uuid.uuid4().hex
        self.root = REPO / 'build' / 'android_practice_process_runs' / self.run_id
        self.root.mkdir(parents=True)
        self.remote_root = f'{REMOTE_BASE}/{self.run_id}'
        sdk = os.environ.get('ANDROID_SDK_ROOT') or os.environ.get('ANDROID_HOME')
        if not sdk:
            raise RuntimeError('Android SDK environment is required')
        self.adb_exe = str(Path(sdk) / 'platform-tools' / ('adb.exe' if os.name == 'nt' else 'adb'))
        self.flutter = shutil.which('flutter.bat' if os.name == 'nt' else 'flutter')
        if not self.flutter:
            raise RuntimeError('Flutter is not available on PATH')
        self.metadata = {'run_id': self.run_id, 'device': self.device, 'avd': self.avd}

    def adb(self, *args, check=True, binary=False):
        return subprocess.run(
            [self.adb_exe, '-s', self.device, *args], check=check,
            capture_output=True, text=not binary, timeout=30,
            creationflags=NO_WINDOW,
        )

    def verify_device(self):
        actual = self.adb('emu', 'avd', 'name').stdout.splitlines()[0].strip()
        if actual != self.avd:
            raise RuntimeError(f'Refusing to operate on AVD {actual!r}')
        if self.adb('shell', 'getprop', 'ro.kernel.qemu').stdout.strip() != '1':
            raise RuntimeError('Expected an emulator, not a physical device')
        packages = self.adb('shell', 'pm', 'list', 'packages', PACKAGE).stdout
        if f'package:{PACKAGE}' in packages.splitlines():
            raise RuntimeError('Use a fresh emulator copy: existing app data is preserved')
        for key in ['ro.build.version.sdk', 'ro.build.version.release', 'ro.product.cpu.abi']:
            self.metadata[key] = self.adb('shell', 'getprop', key).stdout.strip()
        for command in [('wm', 'size'), ('wm', 'density'), ('settings', 'get', 'global', 'airplane_mode_on')]:
            self.metadata[' '.join(command)] = self.adb('shell', *command).stdout.strip()
        self.write_json('environment.json', self.metadata)

    def definitions(self, phase):
        values = {
            'PRACTICE_PROCESS_TEST_BASE': REMOTE_BASE,
            'PRACTICE_PROCESS_TEST_ROOT': self.remote_root,
            'PRACTICE_PROCESS_TEST_PHASE': phase,
            'PRACTICE_PROCESS_TEST_QUALITY': '1',
            'PRACTICE_PROCESS_TEST_WORKFLOW': '1',
        }
        if self.fault:
            values['PRACTICE_PROCESS_TEST_QUALITY'] = '0'
            values['PRACTICE_PROCESS_TEST_WORKFLOW'] = '0'
            values['PRACTICE_PROCESS_TEST_BREAK'] = self.fault
        if getattr(self, 'scenario', None):
            values['PRACTICE_PROCESS_TEST_QUALITY'] = '0'
            values['PRACTICE_PROCESS_TEST_WORKFLOW'] = '0'
            values['PRACTICE_PROCESS_TEST_SCENARIO'] = self.scenario
            if self.scenario == 'ownership':
                values['PRACTICE_PROCESS_TEST_BREAK'] = 'ownership'
        return [f'--dart-define={key}={value}' for key, value in values.items()]

    def write_json(self, name, value):
        (self.root / name).write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')

    def prepare(self):
        self.verify_device()
        print(f'Run directory: {self.root}', flush=True)
        command = [self.flutter, 'build', 'apk', '--debug', '--no-pub',
                   '--target-platform', 'android-x64', '-t', TARGET,
                   *self.definitions('fault' if self.fault or self.scenario == 'ownership'
                                     else self.scenario or 'first')]
        print('Building isolated Android integration target', flush=True)
        with (self.root / 'build.log').open('w', encoding='utf-8') as output:
            subprocess.run(command, cwd=REPO, stdout=output, stderr=subprocess.STDOUT,
                           check=True, timeout=1800, creationflags=NO_WINDOW)
        apk = REPO / 'build' / 'app' / 'outputs' / 'flutter-apk' / 'app-debug.apk'
        with apk.open('rb') as binary:
            self.metadata['initial_apk_sha256'] = hashlib.file_digest(binary, 'sha256').hexdigest()
        with zipfile.ZipFile(apk) as archive:
            for name in ['lib/x86_64/libflutter.so', 'lib/x86_64/libfjs.so',
                         'assets/flutter_assets/kernel_blob.bin']:
                if archive.getinfo(name).file_size == 0:
                    raise RuntimeError(f'Empty native library or kernel snapshot: {name}')
        self.write_json('environment.json', self.metadata)
        install = self.adb('install', '-t', str(apk))
        if 'Success' not in install.stdout:
            raise RuntimeError(f'APK installation failed: {install.stdout}')
        # All shell path components are fixed or a generated hexadecimal UUID.
        self.adb('shell', 'run-as', PACKAGE, 'mkdir', '-p', self.remote_root)
        self.adb('shell', 'run-as', PACKAGE, 'touch', f'{self.remote_root}/.practice-process-test')

    def marker(self, phase):
        # The shell-v2 protocol preserves cat's exit status. exec-out may return
        # zero with "No such file" in stdout before the atomic marker appears.
        result = self.adb('shell', 'run-as', PACKAGE, 'cat', f'{self.remote_root}/{phase}.json', check=False)
        if result.returncode != 0:
            return None
        value = json.loads(result.stdout)
        self.write_json(f'{phase}.json', value)
        return value

    def stop_marked_app(self, marker):
        expected_pid = str(marker['pid'])
        actual_pid = self.adb('shell', 'pidof', PACKAGE).stdout.strip()
        if actual_pid != expected_pid or not expected_pid.isdecimal():
            raise RuntimeError('Marked PID no longer matches the test application')
        cmdline = self.adb('exec-out', 'run-as', PACKAGE, 'cat', f'/proc/{actual_pid}/cmdline').stdout
        if cmdline.split('\0')[0] != PACKAGE:
            raise RuntimeError('Refusing to stop a process outside the test package')
        self.adb('shell', 'am', 'force-stop', PACKAGE)
        if self.adb('shell', 'pidof', PACKAGE, check=False).stdout.strip():
            raise RuntimeError('App process survived force-stop')

    def capture(self, phase, copy_apk=True):
        screenshot = self.adb('exec-out', 'screencap', '-p', binary=True).stdout
        if not screenshot.startswith(b'\x89PNG\r\n\x1a\n'):
            raise RuntimeError('Device screenshot is not a PNG')
        (self.root / f'{phase}.png').write_bytes(screenshot)
        if copy_apk:
            apk = REPO / 'build' / 'app' / 'outputs' / 'flutter-apk' / 'app-debug.apk'
            shutil.copyfile(apk, self.root / f'{phase}.apk')

    def forward_fault_service(self, ready):
        # Validate before requesting any device mutation. tcp:0 allocates a
        # private host port rather than replacing another project's mapping.
        expected_pid = str(ready['pid'])
        if not expected_pid.isdecimal() or self.adb('shell', 'pidof', PACKAGE).stdout.strip() != expected_pid:
            raise RuntimeError('VM endpoint PID no longer matches the test application')
        log = self.adb('logcat', '-d', f'--pid={expected_pid}', '-s', 'flutter').stdout
        endpoint = device_vm_uri(log)
        result = self.adb('forward', 'tcp:0', f'tcp:{urlsplit(endpoint).port}')
        port = result.stdout.strip()
        uri = forwarded_vm_uri(endpoint, port)
        self.fault_forward = f'tcp:{port}'
        self.write_json('fault-ready-device.json', ready)
        self.write_json('fault-ready.json', {**ready, 'vm_service': uri})
        (self.root / '.practice-process-test').write_text('android forwarded VM\n', encoding='utf-8')
        return uri

    def close_fault_forward(self):
        mapping = getattr(self, 'fault_forward', None)
        if mapping is not None:
            self.adb('forward', '--remove', mapping)
            self.fault_forward = None

    def release_failed_save(self):
        data = self.marker('lock-failed')
        if data is None:
            return False
        for key in ['cursor', 'receipts', 'events', 'tasks', 'outbox', 'reviewed']:
            if data.get(key) != 0:
                raise RuntimeError(f'Failed save advanced {key}; refusing lock release')
        self.capture('lock-failed', copy_apk=False)
        self.adb('shell', 'run-as', PACKAGE, 'touch', f'{self.remote_root}/lock-release')
        print('first: verified failed save has zero published counters; releasing lock', flush=True)
        return True

    def run_phase(self, phase, terminate):
        command = [self.flutter, 'test', '--no-pub', '-d', self.device,
                   TARGET, '--reporter', 'expanded', *self.definitions(phase)]
        print(f'{phase}: launching a new Android application process', flush=True)
        with (self.root / f'{phase}.log').open('w', encoding='utf-8') as output:
            process = subprocess.Popen(command, cwd=REPO, stdout=output,
                                       stderr=subprocess.STDOUT, creationflags=NO_WINDOW)
            deadline = time.monotonic() + 1200
            released_lock = False
            try:
                while time.monotonic() < deadline:
                    if phase == 'first' and not released_lock:
                        released_lock = self.release_failed_save()
                    data = self.marker(phase)
                    if data is not None:
                        self.capture(phase)
                        if terminate:
                            self.stop_marked_app(data)
                            code = process.wait(timeout=60)
                            if code == 0:
                                raise RuntimeError('Terminated test unexpectedly returned success')
                        else:
                            self.collect()
                            self.adb('shell', 'run-as', PACKAGE, 'touch',
                                     f'{self.remote_root}/evidence-collected')
                            if process.wait(timeout=120) != 0:
                                raise RuntimeError(f'{phase}: test failed; inspect the phase log')
                        print(f'{phase}: PID {data["pid"]}, cursor {data["cursor"]}, '
                              f'receipts {data["receipts"]}, qualities {data.get("qualities", [])}', flush=True)
                        return data
                    if process.poll() is not None:
                        raise RuntimeError(f'{phase}: exited {process.returncode} without a marker')
                    time.sleep(1)
                raise TimeoutError(f'{phase}: no completion marker; inspect the phase log')
            finally:
                if process.poll() is None:
                    # Stop only this controller's runner tree, never shared ADB.
                    if os.name == 'nt':
                        subprocess.run(['taskkill', '/PID', str(process.pid), '/T', '/F'],
                                       capture_output=True, creationflags=NO_WINDOW, check=False)
                    else:
                        process.terminate()
                    process.wait(timeout=30)

    def collect(self):
        # Only collect after the final restart and assertions. Never open SQLite
        # externally between a forced stop and the next production bootstrap.
        remote_archive = f'{REMOTE_BASE}/{self.run_id}.tar'
        self.adb('shell', 'run-as', PACKAGE, 'tar', '-cf', remote_archive,
                 '-C', self.remote_root, '.')
        data = self.adb('exec-out', 'run-as', PACKAGE, 'cat', remote_archive, binary=True).stdout
        archive = self.root / 'device-evidence.tar'
        archive.write_bytes(data)
        with tarfile.open(archive) as evidence:
            evidence.extractall(self.root / 'device', filter='data')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--device', required=True)
    parser.add_argument('--avd', required=True)
    scenarios = parser.add_mutually_exclusive_group()
    scenarios.add_argument('--fault', choices=['before', 'transaction', 'ack', 'consumed', 'final'])
    scenarios.add_argument('--scenario', choices=['backup', 'ownership'])
    args = parser.parse_args()
    run = AndroidRun(args)
    if args.scenario == 'ownership':
        from android_ownership_fixture import ownership_fixture
        from android_ownership_bundle import prepare_bundle, staged_bundle
        from android_practice_ownership_runner import run_ownership
        bundle = prepare_bundle(run)
        with staged_bundle(REPO, bundle), ownership_fixture(REPO, run.root / 'native-fixture'):
            run.prepare()
            run_ownership(run)
        return
    run.prepare()
    if args.scenario == 'backup':
        from android_practice_backup_runner import run_backup
        run_backup(run)
        return
    if args.fault:
        from android_practice_fault_runner import run_fault
        run_fault(run)
        return
    rows = [run.run_phase('first', True), run.run_phase('second', True), run.run_phase('verify', False)]
    if len({row['pid'] for row in rows}) != 3:
        raise RuntimeError('Expected three distinct application processes')
    if len({row['session_id'] for row in rows}) != 1:
        raise RuntimeError('Restarts changed the original session identity')
    if len({json.dumps(row['goal'], sort_keys=True) for row in rows}) != 1:
        raise RuntimeError('Restarts changed the saved goal or deadline')
    retry = rows[0].get('save_retry', {}).get('retried', {})
    if retry.get('quality') != 1 or retry.get('receipts') != 1 or not retry.get('original_timestamp'):
        raise RuntimeError('Original failed answer was not retried exactly once')
    for row, expected in zip(rows, [2, 4, 4]):
        if row['cursor'] != expected or row['receipts'] != expected or row['events'] != expected:
            raise RuntimeError('Unexpected committed answer counts')
        if row['outbox'] != 0 or row['journal_mode'] != 'wal':
            raise RuntimeError('Pending tasks or unexpected SQLite journal mode')
    workflow = rows[-1]['workflow']
    if workflow != {'receipts': 5, 'events': 5, 'history': 2, 'notebook': 0,
                    'todayReviewed': 5, 'sessions': 2, 'integrity': 'ok'}:
        raise RuntimeError(f'Unexpected final workflow: {workflow}')
    run.write_json('result.json', {'status': 'passed', 'processes': rows, 'environment': run.metadata})
    print('PASS: three Android app processes, original qualities, report/retry flow and SQLite integrity', flush=True)


if __name__ == '__main__':
    main()

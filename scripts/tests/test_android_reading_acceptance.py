import json
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from android_reading_acceptance import DB_PATH, PhysicalDevice, stage
from android_reading_acceptance_bundle import (
    ABI, APK, APP, CATALOG, DATABASE, FORMAT, NATIVE, TARGETS,
    inspect_apk, prepare_fixture, read_kit, sha256,
)


BOOT = 'edba8e69-4555-4d81-8cd3-b64cfe37e792'
PACKAGE_PATH = f'/data/app/~~test=/{APP}-1/base.apk'
APK_SHA, DB_SHA = 'a' * 64, 'b' * 64
RECEIPT = {'apk': {'apkSha256': APK_SHA}, 'fixture': {'fixtureSha256': DB_SHA}}


class InspectDevice(PhysicalDevice):
    def __init__(self, serial='physical-123', authorization='device', qemu='0', abi=ABI):
        super().__init__('adb', serial)
        self.calls = []
        self.authorization = authorization
        self.qemu = qemu
        self.abi = abi

    def _run(self, *args):
        self.calls.append(args)
        if args == ('devices', '-l'):
            return subprocess.CompletedProcess(args, 0, f'{self.serial} {self.authorization} model:Example\n', '')
        assert args[:2] == ('-s', self.serial), args
        request = args[2:]
        properties = {
            'ro.hardware': 'qcom', 'ro.kernel.qemu': self.qemu, 'ro.boot.qemu': '0',
            'ro.product.cpu.abilist': f'{self.abi},armeabi-v7a',
            'sys.boot_completed': '1', 'ro.product.model': 'Test hardware',
            'ro.build.version.release': '15', 'ro.build.version.sdk': '35',
        }
        if request[0:2] == ('shell', 'getprop'):
            output = properties[request[-1]]
        elif request[:2] == ('shell', 'settings'):
            assert request[2:5] == ('--user', '12', 'get')
            output = {'font_scale': '1.4', 'airplane_mode_on': '1', 'wifi_on': '0',
                      'mobile_data': '0', 'default_input_method': 'ime/.Service',
                      'enabled_accessibility_services': 'talkback/.Service',
                      'tts_default_synth': 'tts.engine'}[request[-1]]
        elif request[:3] == ('shell', 'pm', 'path'):
            assert request == ('shell', 'pm', 'path', '--user', '12', APP)
            return subprocess.CompletedProcess(args, 1, '', '')
        else:
            output = {
                ('shell', 'uname', '-m'): 'aarch64',
                ('shell', 'am', 'get-current-user'): '12',
                ('shell', 'cat', '/proc/sys/kernel/random/boot_id'): BOOT,
                ('shell', 'dumpsys', 'connectivity'): '  Active default network: None\n',
                ('shell', 'wm', 'size'): 'Physical size: 750x1334',
                ('shell', 'wm', 'density'): 'Physical density: 320',
            }[request]
        return subprocess.CompletedProcess(args, 0, output, '')


class StagingDevice:
    def __init__(self, package=None, fixture=None, installed_sha=APK_SHA, sidecar=False, default='none'):
        self.package = package
        self.fixture = fixture
        self.installed_sha = installed_sha
        self.sidecar = sidecar
        self.default = default
        self.calls = []

    def inspect(self):
        return {'bootId': BOOT, 'user': 12, 'airplane': '1', 'wifi': '0',
                'defaultNetwork': self.default, 'acceptancePackageInstalled': self.package is not None}

    def identity(self):
        return BOOT, 12

    def package_path(self, user):
        assert user == 12
        return self.package

    def assert_stopped(self):
        self.calls.append(('stopped',))

    def exists(self, user, path):
        assert user == 12
        return self.fixture is not None if path == DB_PATH else self.sidecar

    def read(self, *args):
        self.calls.append(args)
        if args[:2] == ('shell', 'sha256sum'):
            assert args[-1].startswith('/data/local/tmp/reading-acceptance-')
            return f'{APK_SHA if args[-1].endswith(".apk") else DB_SHA}  {args[-1]}'
        if args[:3] == ('shell', 'pm', 'install'):
            assert args[3:6] == ('-R', '--user', '12')
            assert args[-1].startswith('/data/local/tmp/reading-acceptance-')
            self.package = PACKAGE_PATH
            return 'Success'
        if args[0] == 'push' or args[:3] == ('shell', 'rm', '-f'):
            assert args[-1].startswith('/data/local/tmp/reading-acceptance-')
            return ''
        raise AssertionError(args)

    def private(self, user, *args):
        assert user == 12
        self.calls.append(('private', user, *args))
        if args[0] == 'sha256sum':
            return f'{self.fixture if args[-1] == DB_PATH else self.installed_sha}  {args[-1]}'
        assert args[:2] == ('sh', '-c') and f' {DB_PATH}' in args[2]
        assert DB_SHA in args[2] and ' ln ' in args[2]
        assert self.fixture is None
        self.fixture = DB_SHA
        return ''


class ReadingDeviceTest(unittest.TestCase):
    def test_inspects_only_the_selected_authorized_arm64_device(self):
        device = InspectDevice()
        result = device.inspect()
        self.assertEqual((result['bootId'], result['user'], result['defaultNetwork']), (BOOT, 12, 'none'))
        self.assertEqual(result['defaultInputMethod'], 'ime/.Service')
        self.assertEqual(result['accessibilityServices'], 'talkback/.Service')
        self.assertFalse(result['acceptancePackageInstalled'])
        self.assertNotIn('install', [arg for call in device.calls for arg in call])
        self.assertNotIn('put', [arg for call in device.calls for arg in call])

    def test_rejects_unauthorized_and_emulated_or_incompatible_devices(self):
        unauthorized = InspectDevice(authorization='unauthorized')
        with self.assertRaisesRegex(ValueError, 'absent or has not authorized'):
            unauthorized.inspect()
        self.assertEqual(unauthorized.calls, [('devices', '-l')])
        for device in (InspectDevice(qemu='1'), InspectDevice(abi='x86_64')):
            with self.assertRaisesRegex(ValueError, 'physical device is required'):
                device.inspect()
        with self.assertRaisesRegex(ValueError, 'authorized physical'):
            InspectDevice('emulator-5554')

    def _stage(self, device):
        with patch('android_reading_acceptance.inspect_apk', return_value=RECEIPT['apk']):
            return stage(device, Path('read-kit'), RECEIPT, Path('android-sdk'))

    def test_new_install_uses_no_replacement_and_stages_only_the_isolated_database(self):
        device = StagingDevice()
        result = self._stage(device)
        self.assertTrue(result['installedNewPackage'])
        self.assertTrue(result['wroteNewFixture'])
        self.assertTrue(result['device']['acceptancePackageInstalled'])
        self.assertEqual((result['applicationId'], result['fixtureSha256']), (APP, DB_SHA))
        self.assertEqual(len([call for call in device.calls if call[0] == 'push']), 2)
        self.assertEqual(len([call for call in device.calls if call[:3] == ('shell', 'rm', '-f')]), 2)

    def test_exact_retry_uses_existing_package_and_never_replaces_a_fixture(self):
        staged = StagingDevice(package=PACKAGE_PATH, fixture=DB_SHA)
        result = self._stage(staged)
        self.assertFalse(result['installedNewPackage'])
        self.assertFalse(result['wroteNewFixture'])
        self.assertFalse(any(call[0] == 'push' for call in staged.calls))

        partial = StagingDevice(package=PACKAGE_PATH)
        result = self._stage(partial)
        self.assertFalse(result['installedNewPackage'])
        self.assertTrue(result['wroteNewFixture'])
        self.assertEqual(len([call for call in partial.calls if call[0] == 'push']), 1)

        changed = StagingDevice(package=PACKAGE_PATH, fixture='c' * 64)
        with self.assertRaisesRegex(ValueError, 'Device reading fixture'):
            self._stage(changed)
        self.assertFalse(any(call[0] == 'push' for call in changed.calls))

    def test_conflicting_package_sidecar_or_network_prevents_writes(self):
        for device, reason in (
            (StagingDevice(package=PACKAGE_PATH, installed_sha='c' * 64), 'Installed APK'),
            (StagingDevice(package=PACKAGE_PATH, sidecar=True), 'sidecar'),
            (StagingDevice(default='100'), 'offline'),
        ):
            with self.subTest(reason=reason):
                with self.assertRaisesRegex(ValueError, reason):
                    self._stage(device)
                self.assertFalse(any(call[0] == 'push' for call in device.calls))

    def test_boot_change_prevents_install_even_after_transfer(self):
        device = StagingDevice()
        device.identity = lambda: ('different boot', 12)
        with self.assertRaisesRegex(ValueError, 'boot or active user changed'):
            self._stage(device)
        self.assertTrue(any(call[0] == 'push' for call in device.calls))
        self.assertTrue(any(call[:3] == ('shell', 'rm', '-f') for call in device.calls))
        self.assertFalse(any(call[:3] == ('shell', 'pm', 'install') for call in device.calls))


def make_source(root, with_receipt=False):
    folder = root / 'closed' / 'support'
    folder.mkdir(parents=True)
    database = folder / DATABASE
    db = sqlite3.connect(database)
    try:
        db.executescript('''
            CREATE TABLE study_reading_material_v1(id,title,digest,status,opened_at,payload,progress);
            CREATE TABLE study_reading_target_v1(material_id,target_index,word);
            CREATE TABLE wordbooks(id,name);
            CREATE TABLE words(id,wordbook_id,word);
            CREATE TABLE practice_answer_receipts(session_id);
            INSERT INTO wordbooks VALUES (4,'Station words');
            INSERT INTO words VALUES (7,4,'transfer');
        ''')
        payload = json.dumps({'language': 'en', 'targets': [
            {'word': word, 'wordId': 7 + index, 'book': 4}
            for index, word in enumerate(TARGETS)
        ]})
        progress = json.dumps({'status': 1, 'paragraph': 2, 'openedAt': 500, 'unfamiliar': [0],
                               'translations': [2], 'answers': [0]})
        db.execute('INSERT INTO study_reading_material_v1 VALUES (?,?,?,?,?,?,?)',
                   ('id1', 'Station transfer', 'material-digest', 1, 500, payload, progress))
        db.executemany('INSERT INTO study_reading_target_v1 VALUES (?,?,?)',
                       [('id1', idx, word) for idx, word in enumerate(TARGETS)])
        if with_receipt:
            db.execute("INSERT INTO practice_answer_receipts VALUES ('unexpected')")
        db.commit()
    finally:
        db.close()
    (root / 'verified.json').write_text(json.dumps({
        'closedFilesSha256': {f'support/{DATABASE}': sha256(database)},
        'sqliteQuickCheck': 'ok', 'materialCount': 1, 'targetCount': 3, 'receipts': 0, 'memoryEvents': 0,
        'audio': {'ready': {'word': 'transfer', 'wordId': 7, 'wordbookId': 4}},
    }), encoding='utf-8')
    return database


class ReadingKitTest(unittest.TestCase):
    def test_closed_fixture_resets_progress_and_preserves_source(self):
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp).resolve()
            source = make_source(folder / 'verified')
            original = sha256(source)
            result = prepare_fixture(folder / 'verified', folder / DATABASE)
            self.assertEqual(result['sourceSha256'], original)
            self.assertEqual(sha256(source), original)
            self.assertEqual(result['fixtureSha256'], sha256(folder / DATABASE))
            self.assertEqual(result['playbackWord']['word'], 'transfer')
            self.assertEqual(result['targets'], list(TARGETS))
            self.assertEqual(result['progress'], {'status': 0, 'paragraph': 0, 'openedAt': 0,
                                                  'unfamiliar': [], 'translations': [], 'answers': []})

    def test_fixture_rejects_a_changed_snapshot_or_formal_receipts(self):
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp).resolve()
            source = make_source(folder / 'verified', with_receipt=True)
            with self.assertRaisesRegex(ValueError, 'formal practice record'):
                prepare_fixture(folder / 'verified', folder / DATABASE)
            with source.open('ab') as stream:
                stream.write(b'changed')
            with self.assertRaisesRegex(ValueError, 'closed database'):
                prepare_fixture(folder / 'verified', folder / DATABASE)
            self.assertFalse((folder / DATABASE).exists())

    def test_empty_wal_and_shared_memory_do_not_modify_the_archived_snapshot(self):
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp).resolve()
            source = make_source(folder / 'verified')
            wal = source.with_name(source.name + '-wal')
            shm = source.with_name(source.name + '-shm')
            wal.write_bytes(b'')
            shm.write_bytes(b'auxiliary file')
            prepare_fixture(folder / 'verified', folder / DATABASE)
            self.assertEqual(wal.read_bytes(), b'')
            self.assertEqual(shm.read_bytes(), b'auxiliary file')
            wal.write_bytes(b'unarchived pages')
            with self.assertRaisesRegex(ValueError, 'closed database'):
                prepare_fixture(folder / 'verified', folder / 'next.db')
            self.assertFalse((folder / 'next.db').exists())

    def test_kit_rejects_changed_file_bytes(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)
            (path / APK).write_bytes(b'app')
            (path / DATABASE).write_bytes(b'db')
            summary = {'format': FORMAT, 'applicationId': APP, 'requiredAbi': ABI,
                       'apk': {'apkSha256': sha256(path / APK)},
                       'fixture': {'fixtureSha256': sha256(path / DATABASE)}}
            (path / 'kit.json').write_text(json.dumps(summary), encoding='utf-8')
            self.assertEqual(read_kit(path), summary)
            (path / DATABASE).write_bytes(b'other db')
            with self.assertRaisesRegex(ValueError, 'SHA-256'):
                read_kit(path)

    def test_apk_requires_isolated_package_and_aarch64_elf_headers(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / APK
            badging = f"package: name='{APP}' versionCode='1'\napplication-debuggable\n"
            signature = 'Verified using v2 scheme (APK Signature Scheme v2): true'
            for machine in (b'\xb7\x00', b'\x3e\x00'):
                with ZipFile(path, 'w') as archive:
                    for lib in NATIVE:
                        archive.writestr(f'lib/{ABI}/{lib}', bytes.fromhex('7f454c460201') + b'\0' * 12 + machine)
                    archive.writestr(f'assets/flutter_assets/{CATALOG}', 'Catalog')
                    archive.writestr('assets/flutter_assets/kernel_blob.bin', b'debug')
                with patch('android_reading_acceptance_bundle._output', side_effect=[badging, signature]):
                    if machine == b'\xb7\x00':
                        self.assertEqual(inspect_apk(path, Path('.'))['includedAbis'], [ABI])
                    else:
                        with self.assertRaisesRegex(ValueError, 'AArch64 ELF64'):
                            inspect_apk(path, Path('.'))
            with patch('android_reading_acceptance_bundle._output', return_value="package: name='group.zn.xianyushengxi'"):
                with self.assertRaisesRegex(ValueError, 'debuggable'):
                    inspect_apk(path, Path('.'))


if __name__ == '__main__':
    unittest.main()

"""Exercise the production reader through Android's active accessibility window."""

import argparse
import json
import os
import re
import shutil
import sqlite3
import subprocess
import tempfile
import uuid
from contextlib import closing
from pathlib import Path
from zipfile import ZipFile

from inventory import digest
from local_capacity_android import APP, Device, extract_batch, stopped, write
from local_directory_android import database_sidecars
from run_android_reading_recovery import system_state


REPO = Path(__file__).resolve().parents[1]
PROBE = 'group.zn.reading.accessibilityprobe'
ACCEPTANCE_APP = f'{APP}.lexiconacceptance'
SOURCE = REPO / 'integration_test/android_support/ReadingAccessibilityProbe.java'
DATABASE = 'files/vocabulary.db'
MATERIAL = 'study_reading_material_v1'
INDEX = 'study_reading_target_v1'
LEDGERS = ('practice_sessions', 'practice_answer_receipts', 'word_memory_events')


def build_probe(sdk, java, out):
    tools = sdk / 'build-tools/36.0.0'
    platform = sdk / 'platforms/android-36/android.jar'
    java = java / 'bin'
    out.mkdir()
    classes = out / 'classes'
    dex = out / 'dex'
    classes.mkdir()
    dex.mkdir()
    manifest = out / 'AndroidManifest.xml'
    manifest.write_text(f'''<manifest xmlns:android="http://schemas.android.com/apk/res/android"
        package="{PROBE}">
      <uses-sdk android:minSdkVersion="24" android:targetSdkVersion="36" />
      <application android:debuggable="true" android:label="Reading accessibility probe" />
      <instrumentation android:name=".ReadingAccessibilityProbe" android:targetPackage="{PROBE}" />
    </manifest>
    ''', encoding='utf-8')
    jar, unsigned, aligned, signed, key = (
        out / name for name in ('probe.jar', 'unsigned.apk', 'aligned.apk', 'probe.apk', 'probe.p12')
    )
    signing = ['-storepass', 'android', '-keypass', 'android']
    commands = [
        [java / 'javac.exe', '--release', '8', '-encoding', 'UTF-8', '-classpath', platform,
         '-d', classes, SOURCE],
        [java / 'jar.exe', '--create', '--file', jar, '-C', classes, '.'],
        [tools / 'd8.bat', '--lib', platform, '--min-api', '24', '--output', dex, jar],
        [tools / 'aapt.exe', 'package', '-f', '-M', manifest, '-I', platform, '-F', unsigned],
    ]
    with (out / 'build.log').open('xb') as log:
        for command in commands:
            subprocess.run(command, check=True, stdout=log, stderr=subprocess.STDOUT)
        with ZipFile(unsigned, 'a') as apk:
            apk.write(dex / 'classes.dex', 'classes.dex')
        for command in [
            [tools / 'zipalign.exe', '-f', '4', unsigned, aligned],
            [java / 'keytool.exe', '-genkeypair', '-keystore', key, '-alias', 'test', *signing,
             '-keyalg', 'RSA', '-keysize', '2048', '-validity', '3650', '-dname', 'CN=Reading test'],
            [tools / 'apksigner.bat', 'sign', '--ks', key, '--ks-key-alias', 'test',
             '--ks-pass', 'pass:android', '--key-pass', 'pass:android', '--out', signed, aligned],
            [tools / 'apksigner.bat', 'verify', '--verbose', signed],
        ]:
            subprocess.run(command, check=True, stdout=log, stderr=subprocess.STDOUT)
    return signed


def seed_fixture(source, destination):
    report = json.loads((source / 'verified.json').read_bytes())
    db = source / 'closed/support/vocabulary.db'
    assert report['deletedSource']['practiceCandidates'] == 0
    assert digest(db) == report['closedFilesSha256']['support/vocabulary.db']
    assert not any(name.startswith('support/vocabulary.db-') for name in report['closedFilesSha256'])
    shutil.copyfile(db, destination)
    with closing(sqlite3.connect(destination)) as connection, connection:
        ((title, progress),) = connection.execute(f'SELECT title,progress FROM {MATERIAL}').fetchall()
        assert title == 'Station transfer'
        progress = json.loads(progress)
        progress.update(paragraph=0, unfamiliar=[], translations=[], answers=[])
        assert connection.execute(
            f'UPDATE {MATERIAL} SET progress=?', [json.dumps(progress, separators=(',', ':'))],
        ).rowcount == 1
    return report['deletedSource']['wordbookId']


def read_rows(database, source_book):
    with closing(sqlite3.connect(database.as_uri() + '?mode=ro', uri=True)) as db:
        db.row_factory = sqlite3.Row
        assert [row[0] for row in db.execute('PRAGMA quick_check')] == ['ok']
        (row,) = db.execute(f'SELECT * FROM {MATERIAL}').fetchall()
        targets = [tuple(target) for target in db.execute(
            f'SELECT material_id,target_index,word FROM {INDEX} ORDER BY target_index',
        )]
        assert targets == [(row['id'], index, word) for index, word in enumerate(
            ('transfer', 'platform', 'wait'),
        )]
        assert db.execute('SELECT id FROM wordbooks WHERE id=?', [source_book]).fetchone() is None
        assert db.execute('SELECT id FROM words WHERE wordbook_id=?', [source_book]).fetchone() is None
        tables = {row[0] for row in db.execute("SELECT name FROM sqlite_schema WHERE type='table'")}
        for table in tables.intersection(LEDGERS):
            assert db.execute(f'SELECT count(*) FROM {table}').fetchone()[0] == 0
        return dict(row), sorted(tables.intersection(LEDGERS))


def verify_database(seed, archive, sidecars, source_book):
    before, original_ledgers = read_rows(seed, source_book)
    with tempfile.TemporaryDirectory(prefix='reading-a11y-', dir=archive.parent) as scratch:
        copy = Path(scratch) / 'vocabulary.db'
        for suffix in ('', *sidecars):
            shutil.copyfile(archive / f'{DATABASE}{suffix}', copy.with_name(copy.name + suffix))
        after, final_ledgers = read_rows(copy, source_book)
    assert original_ledgers == final_ledgers
    opened_at = after.pop('opened_at')
    progress = json.loads(after.pop('progress'))
    assert opened_at > before.pop('opened_at')
    before.pop('progress')
    assert after == before
    assert progress == {
        'status': 1, 'paragraph': 2, 'openedAt': opened_at, 'unfamiliar': [0],
        'translations': [2], 'answers': [0],
    }
    return {'sqliteQuickCheck': 'ok', 'progress': progress, 'emptyLedgerTables': final_ledgers,
            'sourceBookId': source_book, 'targets': 3, 'materials': 1}


def stage(device, apk, probe, fixture):
    stopped(device)
    packages = device.read('shell', 'pm', 'list', 'packages').splitlines()
    if any(f'package:{package}' in packages for package in (device.package, PROBE)):
        raise ValueError('The application and accessibility probe must be fresh installs')
    for filename in (apk, probe):
        assert device.read('install', str(filename)).splitlines()[-1] == 'Success'
    device.read('shell', 'pm', 'path', device.package)
    if device.private('sh', '-c', f"'test ! -e {DATABASE} && echo absent'") != 'absent':
        raise ValueError('The production database already exists on this guest')
    remote = f'/data/local/tmp/reading-a11y-{uuid.uuid4().hex}.db'
    device.read('push', str(fixture), remote)
    try:
        device.private('sh', '-c', f"'mkdir -p files && cp {remote} {DATABASE}'")
    finally:
        device.read('shell', 'rm', '-f', remote)
    app_root = f'/data/user/0/{device.package}'
    assert device.hashes(app_root, [DATABASE]) == {DATABASE: digest(fixture)}


def exercise(device, out, *, verify_input=False):
    package = device.package
    try:
        activity = device.read('shell', 'am', 'start', '-n', f'{package}/{APP}.MainActivity')
        (out / 'activity.log').write_text(activity + '\n', encoding='utf-8')
        assert activity.startswith('Starting: Intent') and 'Error' not in activity
        command = [*device.adb, 'shell', 'am', 'instrument', '-w', '-e', 'readingPackage', package]
        if verify_input:
            command.extend(('-e', 'readingInput', 'true'))
        command.append(f'{PROBE}/.ReadingAccessibilityProbe')
        completed = subprocess.run(command, capture_output=True, encoding='utf-8', timeout=150)
        log = completed.stdout
        (out / 'instrumentation.log').write_text(log + completed.stderr, encoding='utf-8')
        result = re.search(r'^INSTRUMENTATION_RESULT: readingAccessibilityJson=(.+)$', log, re.M)
        if completed.returncode or result is None or 'INSTRUMENTATION_CODE: -1' not in log.splitlines():
            raise RuntimeError(f'Android accessibility assertions failed. See {out}/instrumentation.log')
        trace = json.loads(result.group(1))
        if trace['package'] != package or not any(
            action['action'] == 'deletedSourceReplay' and action['candidateCount'] == 0
            and action['launchEnabled'] is False for action in trace['actions']
        ):
            raise RuntimeError('The probe did not return the deleted-source replay evidence')
        if verify_input and not any(action['action'] == 'copyAndPaste' for action in trace['actions']):
            raise RuntimeError('The probe did not return input and clipboard evidence')
        pid, = device.read('shell', 'pidof', package).split()
        return trace | {'pid': int(pid)}
    except (AssertionError, RuntimeError, subprocess.SubprocessError):
        (out / 'activity-state.log').write_text(
            device.read('shell', 'dumpsys', 'activity', 'activities') + '\n', encoding='utf-8',
        )
        (out / 'crash.log').write_text(device.read('logcat', '-b', 'crash', '-d') + '\n', encoding='utf-8')
        raise
    finally:
        device.read('shell', 'am', 'force-stop', package)
        stopped(device)


def run(args):
    env = json.loads(args.environment.read_bytes())
    if env['readOnly'] is not True or (env['serial'], env['avd']) != (args.device, args.avd):
        raise ValueError('Expected a named read-only test emulator')
    device = Device(args.adb, args.device, args.avd, package=args.app_package)
    before = system_state(device, env)
    assert before['display'].splitlines()[-1].endswith('750x1334')
    assert before['density'].splitlines()[-1].endswith('320') and before['fontScale'] == '1.4'
    args.out.mkdir()
    fixture = args.out / 'fixture.db'
    source_book = seed_fixture(args.fixture_evidence, fixture)
    stage(device, args.apk, args.probe, fixture)
    trace = exercise(device, args.out, verify_input=args.verify_input)
    after = system_state(device, env)
    assert before == after
    app_root = f'/data/user/0/{device.package}'
    sidecars = database_sidecars(device, app_root, DATABASE)
    paths = [DATABASE, *(f'{DATABASE}{suffix}' for suffix in sidecars)]
    hashes = device.hashes(app_root, paths)
    archive = args.out / 'closed'
    archive.mkdir()
    extract_batch(device, app_root, paths, hashes, archive)
    proof = verify_database(fixture, archive, sidecars, source_book)
    write(args.out / 'verified.json', {
        'applicationId': device.package, 'apkSha256': digest(args.apk), 'probeSha256': digest(args.probe),
        'probeSourceSha256': digest(SOURCE), 'fixtureSha256': digest(fixture),
        'environment': env, 'viewportAndNetwork': {'before': before, 'after': after},
        'closedFilesSha256': hashes, 'nativeActions': trace, 'database': proof,
    })
    print('Verified Android accessibility actions and the archived production database.', flush=True)


def main():
    if not __debug__:
        raise RuntimeError('Verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest='mode', required=True)
    build = modes.add_parser('build')
    build.add_argument('--sdk', type=Path, default=os.environ.get('ANDROID_SDK_ROOT'))
    build.add_argument('--java', type=Path, default=os.environ.get('JAVA_HOME'))
    build.add_argument('--out', type=Path, required=True)
    check = modes.add_parser('run')
    for key in ('adb', 'apk', 'probe', 'environment', 'fixture-evidence', 'out'):
        check.add_argument(f'--{key}', type=lambda value: Path(value).resolve(), required=True)
    for key in ('device', 'avd'):
        check.add_argument(f'--{key}', required=True)
    check.add_argument('--app-package', choices=(APP, ACCEPTANCE_APP), default=APP)
    check.add_argument('--verify-input', action='store_true', help='Include Android IME and clipboard actions')
    args = parser.parse_args()
    if args.mode == 'build':
        if args.sdk is None or args.java is None:
            parser.error('Set ANDROID_SDK_ROOT / JAVA_HOME or pass --sdk / --java')
        print(build_probe(args.sdk.resolve(), args.java.resolve(), args.out.resolve()))
    else:
        run(args)


if __name__ == '__main__':
    main()

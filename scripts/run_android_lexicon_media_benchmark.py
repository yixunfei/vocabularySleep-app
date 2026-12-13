"""Measure large offline wordbook reads and verify the closed Android install."""

import argparse
from contextlib import closing
import json
from pathlib import Path
import sqlite3
from statistics import median
import subprocess
import uuid

from run_lexicon_directory_update_recovery import REPO, stop_test_tree
from local_capacity_android import APP, PRIVATE, Device, relative_path, scope, stage_files, stopped, write
from inventory import digest
from run_android_lexicon_directory_update_recovery import capture, sidecars


def verify_database(path, book, package_id):
    with closing(sqlite3.connect(path.as_uri() + '?mode=ro&immutable=1', uri=True)) as db:
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
        assert db.execute('PRAGMA foreign_key_check').fetchall() == []
        assert db.execute('SELECT book_id,package_id,generation FROM v2_active_content').fetchall() == [
            (book, package_id, 1)]
        refs = db.execute('SELECT word_id,study_id,package_id,revision FROM v2_app_word_refs').fetchall()
        assert len(refs) == 10 and all(row[2] == package_id for row in refs)
        pinned = db.execute('''
            SELECT word_id,study_id,package_id,revision,question_index,ordinal,overlay_version
            FROM v2_practice_content_items
        ''').fetchall()
        assert len(pinned) == 1 and pinned[0][:4] in refs and pinned[0][4:] == (0, 2, 0)
        assert db.execute('SELECT item_count FROM v2_practice_content_snapshots').fetchall() == [(1,)]
    return dict(integrity='ok', foreignKeyViolations=0, wordReferences=len(refs),
                pinnedItems=len(pinned), pinnedOrdinal=pinned[0][5])


def exercise(device, args, target):
    defines = dict(PRACTICE_PROCESS_TEST_BASE=PRIVATE, PRACTICE_PROCESS_TEST_ROOT=target)
    cmd = [str(args.flutter), 'test', 'integration_test/lexicon_media_benchmark_test.dart',
           '-d', args.device, '--no-pub', '--no-uninstall', '--reporter', 'expanded',
           *(f'--dart-define={key}={value}' for key, value in defines.items())]
    with (args.out / 'flutter.log').open('x', encoding='utf-8') as log:
        process = subprocess.Popen(cmd, cwd=REPO, stdout=log, stderr=subprocess.STDOUT,
                                   creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0))
        try:
            assert process.wait(timeout=600) == 0, 'See flutter.log for the Android test failure'
        finally:
            stop_test_tree(process)
    device.read('shell', 'am', 'force-stop', APP)
    stopped(device)


def main():
    if not __debug__:
        raise RuntimeError('verification requires assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('adb', 'flutter', 'out', 'fixture'):
        parser.add_argument(f'--{key}', required=True, type=lambda value: Path(value).resolve())
    parser.add_argument('--device', required=True)
    parser.add_argument('--avd', required=True)
    parser.add_argument('--package-sha', required=True)
    args = parser.parse_args()
    args.out.mkdir()
    device = Device(args.adb, args.device, args.avd)
    manifest_path = args.fixture / 'manifest.json'
    manifest = json.loads(manifest_path.read_bytes())
    package_id = digest(manifest_path)
    assert package_id == args.package_sha
    expected = {'manifest.json': package_id}
    expected.update({relative_path(row['path']): row['sha256'] for row in manifest['files']})
    assert all(digest(args.fixture / name) == sha for name, sha in expected.items())
    media_bytes = sum(row['bytes'] for row in manifest['files'] if row['kind'] == 'media')
    assert media_bytes == (384 * 1024 + 4) * 1024
    space = device.read('shell', 'df', '-k', '/data').splitlines()[-1].split()
    assert int(space[3]) > (4 * media_bytes) // 1024, 'Insufficient dedicated emulator space'
    target = scope('medbench' + uuid.uuid4().hex[:12])
    device.private('mkdir', '-p', PRIVATE)
    device.private('mkdir', target)
    device.private('touch', f'{target}/.practice-process-test')
    staged = stage_files(device, f'{target}/fixture', args.fixture,
                         {name: args.fixture / name for name in expected}, expected, args.out)
    exercise(device, args, target)
    assert not sidecars(device, target)
    book = manifest['book']['book_id']
    installed = device.hashes(f'{target}/content/versions/{book}/{package_id}', list(expected))
    assert installed == staged == expected
    closed = args.out / 'closed'
    db_file = 'support/vocabulary.db'
    captured = capture(device, target, ['benchmark.json', db_file], closed)
    database = verify_database(closed / db_file, book, package_id)
    report = json.loads((closed / 'benchmark.json').read_bytes())
    assert (report['platform'], report['packageId'], report['mediaBytes']) == ('android', package_id, media_bytes)
    assert type(report['pid']) is int and report['pid'] > 0 and report['installElapsedUs'] > 0
    names = ('plain', 'attached', 'pinned', 'large-0')
    assert [(row['entry'], row['sample']) for row in report['samples']] == [
        (name, sample) for name in names for sample in range(7)]
    assert all(type(row['elapsedUs']) is int and row['elapsedUs'] > 0 for row in report['samples'])
    medians = {name: median(row['elapsedUs'] for row in report['samples'] if row['entry'] == name)
               for name in names}
    write(args.out / 'evidence.json', dict(
        format='wordbook.p6.android-large-media.v1', run=report, medianUs=medians,
        closedDatabase=database, capturedSha256=captured, packageFilesSha256=installed,
        sdk=device.read('shell', 'getprop', 'ro.build.version.sdk'),
        abi=device.read('shell', 'getprop', 'ro.product.cpu.abi'),
        device=device.serial, avd=args.avd, physicalAndroidDevice=False,
        realUserMigrationAllowed=False, releaseAllowed=False,
    ))


if __name__ == '__main__':
    main()

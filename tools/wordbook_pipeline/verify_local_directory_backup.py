"""Verify the full native directory backup against the pinned packages."""

import argparse
import json
import math
import sqlite3
from contextlib import closing
from pathlib import Path, PurePosixPath

from inventory import digest
from local_capacity_android import relative_path, scope as device_scope, write
from verify_local_capacity import order_digest
from verify_local_directory import inspect_copy, inventory, owned, read


def check_reports(run, root, catalog_sha, packages, platform):
    reports = {}
    android = platform == 'android'
    has_install = android or (root/'directory-install.json').exists()
    phases = ('install', 'backup', 'reopen') if has_install else ('backup', 'reopen')
    for phase in phases:
        log = owned(run, f'{phase}.log')
        report = owned(root, f'directory-{phase}.json')
        text = log.read_text(encoding='utf-8-sig')
        assert '967 installed books survive native backup, restore and fresh reopen' in text
        assert ('All tests passed.' if android else 'All tests passed!') in text
        assert 'EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK' not in text
        meta = read(report)
        assert (meta['phase'], meta['catalogSha256']) == (phase, catalog_sha)
        assert (meta['platform'], meta['buildMode']) == (platform, 'profile' if android else 'debug')
        assert type(meta['pid']) is int and meta['pid'] > 0
        if android:
            assert meta == read(owned(run, f'{phase}-device.json'))
            assert meta['pid'] == read(owned(run, f'{phase}-execution.json'))['pid']
        reports[phase] = dict(meta, logSha256=digest(log), reportSha256=digest(report))
    backup, reopened = reports['backup'], reports['reopen']
    assert backup['pid'] == reopened['backupPid'] != reopened['pid']
    if has_install:
        install = reports['install']
        assert install['pid'] == backup['installPid'] and len({report['pid'] for report in reports.values()}) == 3
        assert install['installMicros'] == backup['installMicros'] and install['books'] == len(packages)
        assert backup['reusedInstalledLibrary'] is True
    samples = reopened['details']
    assert backup['books'] == len(samples) == len(packages) == 967
    assert [sample['bookId'] for sample in samples] == list(packages)
    installs = owned(root, 'installs.jsonl')
    rows = [json.loads(line) for line in installs.read_text(encoding='utf-8').splitlines()]
    assert [(row['bookId'], row['packageId']) for row in rows] == [
        (book_id, book['packageSha256']) for book_id, (book, _) in packages.items()]
    assert all(type(row['micros']) is int and row['micros'] > 0 for row in rows)
    for phase in ('install', 'backup', 'verify', 'restore'):
        assert type(backup[f'{phase}Micros']) is int and backup[f'{phase}Micros'] > 0
    assert backup['installMicros'] >= sum(row['micros'] for row in rows)
    assert type(reopened['openMicros']) is int and reopened['openMicros'] > 0
    reopened['timings'] = {}
    for key in ('firstMicros', 'repeatMicros'):
        values = sorted(sample[key] for sample in samples)
        assert all(type(value) is int and value > 0 for value in values)
        reopened['timings'][key] = dict(count=len(values), p50=values[len(values)//2],
                                       p95=values[math.ceil(.95*len(values))-1], max=values[-1])
    reopened['detailsSha256'] = order_digest(reopened.pop('details'))
    backup['installReportSha256'] = digest(installs)
    return reports, samples


def check_database(db_path, tree, expected_root, packages, samples, *, sealed=True):
    sidecars = {}
    for suffix in ('-wal', '-shm', '-journal'):
        name = db_path.name + suffix
        if db_path.with_name(name).exists():
            sidecars[suffix] = owned(db_path.parent, name).stat().st_size
    if sealed:
        assert not sidecars, db_path
    else:
        # The original live-format library is checkpointed before immutable reads.
        assert not sidecars.keys() - {'-wal', '-shm'} and sidecars.get('-wal', 0) == 0
    with closing(sqlite3.connect(db_path.as_uri()+'?mode=ro&immutable=1', uri=True)) as db:
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
        assert db.execute('PRAGMA foreign_key_check').fetchall() == []
        recorded_root, = db.execute('SELECT root FROM v2_content_meta').fetchone()
        if isinstance(expected_root, Path):
            assert Path(recorded_root).resolve() == expected_root.resolve()
        else:
            canonical = '/data/data/' + recorded_root.removeprefix('/data/user/0/') \
                if recorded_root.startswith('/data/user/0/') else recorded_root
            assert canonical == expected_root.as_posix()
        versions = {(book_id, book['packageSha256'], 1) for book_id, (book, _) in packages.items()}
        assert set(db.execute('SELECT book_id,package_id,generation FROM v2_app_books')) == versions
        jobs = {(book_id, book['packageSha256'], book['items'], book['items'], 'complete')
                for book_id, (book, _) in packages.items()}
        stored_jobs = db.execute('''
            SELECT book_id,package_id,expected_items,staged_items,status,staging_ms,adoption_ms
            FROM v2_app_import_jobs
        ''').fetchall()
        assert len(stored_jobs) == len(jobs) and {row[:5] for row in stored_jobs} == jobs
        assert all(type(value) is int and value >= 0 for row in stored_jobs for value in row[5:])
        assert db.execute('SELECT count(*) FROM v2_app_import_rows').fetchone() == (0,)
        verified = [inspect_copy(db, tree, book, original) for book, original in packages.values()]
        items = sum(book['installedItems'] for book in verified)
        for table in ('words', 'v2_app_word_refs', 'v2_study_items'):
            assert db.execute(f'SELECT count(*) FROM {table}').fetchone() == (items,), table
        for sample in samples:
            head = db.execute('''
              SELECT w.id,w.word,s.study_id FROM v2_app_books b
              JOIN words w USING(wordbook_id) JOIN v2_app_word_refs r ON r.word_id=w.id
              JOIN v2_study_items s ON s.study_id=r.study_id
              WHERE b.book_id=? ORDER BY w.sort_index,w.id LIMIT 1
            ''', (sample['bookId'],)).fetchone()
            assert head == (sample['wordId'], sample['headword'], sample['studyId']), sample['bookId']
    versions_root = owned(tree, 'content/versions')
    assert {book.name for book in versions_root.iterdir()} == packages.keys()
    assert all({version.name for version in owned(versions_root, book_id).iterdir()} == {package}
               for book_id, package, _ in versions)
    return dict(sha256=digest(db_path), bytes=db_path.stat().st_size, books=len(verified), items=items,
                sidecarBytes=sidecars,
                packageFiles=sum(book['byteIdenticalFiles'] for book in verified),
                installStagingMillis=sum(row[5] for row in stored_jobs),
                installAdoptionMillis=sum(row[6] for row in stored_jobs),
                orderedBookEvidenceSha256=order_digest(verified))


def android_environment(run, device, phases):
    assert (device['avd'], device['avdProperty'], device['kernelQemu']) == (
        'Lexicon_Plan634_Directory967', 'Lexicon_Plan634_Directory967', '1')
    assert (device['airplane'], device['data'], device['wifi']) == ('1', '0', '0')
    assert (device['api'], device['abi']) == ('37', 'x86_64')
    saved, restored = (read(owned(run, f'apks-{phase}.json')) for phase in ('before', 'restored'))
    assert saved == restored and len(saved) == 4
    assert all(digest(Path(record['path'])).upper() == record['sha256'] for record in saved)
    assert device['serial'] not in owned(run, 'devices-after.txt').read_text(encoding='utf-8-sig')
    apk = digest(owned(run, 'probe.apk'))
    assert apk == owned(run, 'probe-apk.sha256').read_text().strip()
    capacity = {}
    for phase in phases:
        for boundary in ('before', 'after'):
            size, available = map(int, owned(run, f'{phase}-{boundary}.stat').read_text().split())
            assert size > 0 and available > 0
            capacity[f'{phase}-{boundary}'] = size*available
    return dict(environment=device, apkSha256=apk, availableBytes=capacity)


def android_archive_files(root, remote, device, export):
    canonical = PurePosixPath('/data/data' + remote.removeprefix('/data/user/0'))
    assert device['serial'] == export['device'] and device['bootId'] == export['bootId']
    assert export['root'] == remote and export['rootAliases'].keys() == {remote, canonical.as_posix()}
    assert len(set(export['rootAliases'].values())) == 1
    file_hashes = export['fileSha256']
    assert file_hashes.keys() == {path.relative_to(root).as_posix() for path in root.rglob('*')
                                 if path.is_file() and path.name != 'android-extraction.json'}
    for name, sha in file_hashes.items():
        assert name == relative_path(name) and digest(owned(root, name)) == sha, name
    return canonical


def check_android_archive(run, root, catalog_sha, package_files):
    device = read(owned(run, 'device.json'))
    staged = read(owned(run, 'staged.json'))
    extraction = owned(root, 'android-extraction.json')
    export = read(extraction)
    remote = device_scope('android967')
    assert device['serial'] == staged['device'] and staged['root'] == remote
    assert staged['fixtureSha256'] == export['fixtureSha256'] == staged['fileSha256']['catalog.json'] == catalog_sha
    assert staged['files'] == export['inputFiles'] == len(staged['fileSha256']) == package_files + 1
    assert export['stagedUnchanged'] is True and export['packageFilesPerCopy'] == package_files
    extra = android_environment(run, device, ('install', 'backup', 'reopen'))
    canonical = android_archive_files(root, remote, device, export)
    return canonical, dict(extra, exportedFiles=len(export['fileSha256']), inputFiles=export['inputFiles'],
                           sourceSidecarBytes=export['sourceSidecarBytes'], extractionSha256=digest(extraction))


def verify(run, fixture, catalog_sha, platform='windows'):
    _, packages, scope = inventory(fixture, catalog_sha)
    root = owned(run, 'runtime')
    reports, samples = check_reports(run, root, catalog_sha, packages, platform)
    checked_root, extra = (check_android_archive(run, root, catalog_sha, scope['filesVerified'])
                           if platform == 'android' else (root, None))
    backup = owned(root, reports['backup']['backupDirectory'])
    restored = owned(root, reports['backup']['restoredDirectory'])
    assert backup.parent == restored.parent == owned(root, 'artifacts')
    source = owned(root, 'support/vocabulary.db')
    restored_content = checked_root/restored.relative_to(root).as_posix()/'content'
    databases = dict(source=check_database(source, root, checked_root/'content', packages, samples, sealed=False),
                     backup=check_database(owned(backup, 'application.sqlite'), backup,
                                           checked_root/'content', packages, samples),
                     restored=check_database(owned(restored, 'application.sqlite'), restored,
                                             restored_content, packages, samples))
    if extra is not None:
        assert extra['sourceSidecarBytes'] == databases['source']['sidecarBytes']
    for key in ('books', 'items', 'packageFiles', 'installStagingMillis',
                'installAdoptionMillis', 'orderedBookEvidenceSha256'):
        assert len({record[key] for record in databases.values()}) == 1
    assert scope['packagedItems'] == databases['restored']['items'] == 2218084
    assert scope['filesVerified'] == databases['restored']['packageFiles']
    manifest = read(owned(backup, 'manifest.json'))
    receipt = read(owned(restored, 'restored_from.json'))
    expected = [{'book_id': book_id, 'package_id': book['packageSha256']}
                for book_id, (book, _) in sorted(packages.items())]
    assert manifest['release_allowed'] is False
    assert manifest['packages'] == receipt['packages'] == expected
    assert manifest['database']['sha256'] == reports['backup']['backupDatabaseSha256']
    assert manifest['database']['sha256'] == databases['backup']['sha256'] == receipt['source_database_sha256']
    assert manifest['database']['bytes'] == databases['backup']['bytes']
    assert receipt['restored_database_sha256'] == databases['restored']['sha256']
    result = dict(format='wordbook.p6.native-directory-backup.v1', runRoot=run.as_posix(),
                  fixtureSha256=catalog_sha, scope=scope, isolated=True, physicalAndroidDeviceTested=False,
                  releaseAllowed=False, realUserMigrationAllowed=False, databases=databases, reports=reports)
    if extra is not None:
        result['androidDevice'] = extra
    return result


def check_android_restore_archive(run, root, catalog_sha, baseline, source_sha, phases):
    device = read(owned(run, 'device.json'))
    extraction = owned(root, 'android-extraction.json')
    export = read(extraction)
    prior = baseline['reports']['backup']
    assert device['readOnly'] is True
    assert device['bootId'] != baseline['androidDevice']['environment']['bootId']
    assert export['baselineRoot'] == device_scope('android967')
    assert export['fixtureSha256'] == catalog_sha
    assert export['sourceSha256'] == {'directory-backup.json': prior['reportSha256'],
                                     'catalog.json': catalog_sha,
                                     f"{prior['backupDirectory']}/application.sqlite": source_sha}
    assert len(export['fileSha256']) == baseline['scope']['filesVerified'] + 4
    extra = android_environment(run, device, phases)
    canonical = android_archive_files(root, device_scope('android967reuse'), device, export)
    return canonical, dict(extra, exportedFiles=len(export['fileSha256']), extractionSha256=digest(extraction))


def verify_restore_only(run, fixture, catalog_sha, baseline_path, platform='windows'):
    baseline = read(baseline_path)
    assert baseline['format'] == 'wordbook.p6.native-directory-backup.v1'
    assert baseline['fixtureSha256'] == catalog_sha and baseline['isolated'] is True
    prior = baseline['reports']['backup']
    android = platform == 'android'
    build_mode = 'profile' if android else 'debug'
    assert (prior['platform'], prior['buildMode']) == (platform, build_mode)
    previous_root = Path(baseline['runRoot']).resolve(strict=True)
    previous_runtime = owned(previous_root, 'runtime')
    assert digest(owned(previous_runtime, 'directory-backup.json')) == prior['reportSha256']
    source = owned(previous_runtime, prior['backupDirectory'])
    assert source.parent == owned(previous_runtime, 'artifacts')
    source_db = owned(source, 'application.sqlite')
    source_sha = digest(source_db)
    assert source_sha == baseline['databases']['backup']['sha256'] == prior['backupDatabaseSha256']

    root = owned(run, 'runtime')
    reports = {}
    phases = ('restore-only', 'reopen-restore-only')
    for phase in phases:
        log = owned(run, f'{phase}.log')
        report = owned(root, f'directory-{phase}.json')
        assert ('All tests passed.' if android else 'All tests passed!') in log.read_text(encoding='utf-8-sig')
        meta = read(report)
        assert (meta['phase'], meta['catalogSha256']) == (phase, catalog_sha)
        assert (meta['platform'], meta['buildMode']) == (platform, build_mode)
        assert type(meta['pid']) is int and meta['pid'] > 0
        if android:
            assert meta == read(owned(run, f'{phase}-device.json'))
            assert meta['pid'] == read(owned(run, f'{phase}-execution.json'))['pid']
        reports[phase] = dict(meta, logSha256=digest(log), reportSha256=digest(report))

    restore = reports['restore-only']
    reopened = reports['reopen-restore-only']
    assert restore['pid'] == reopened['backupPid'] != reopened['pid']
    assert restore['backupDatabaseSha256'] == source_sha
    assert all(type(value) is int and value > 0
               for value in (prior['restoreMicros'], restore['restoreMicros'], reopened['openMicros']))
    _, packages, scope = inventory(fixture, catalog_sha)
    samples = reopened.pop('details')
    assert scope == baseline['scope']
    assert len(samples) == restore['books'] == len(packages) == 967
    assert [sample['bookId'] for sample in samples] == list(packages)
    reopened['detailsSha256'] = order_digest(samples)
    destination = owned(root, restore['restoredDirectory'])
    assert destination.parent == owned(root, 'artifacts')
    content = destination/'content'
    if android:
        canonical, extra = check_android_restore_archive(run, root, catalog_sha, baseline, source_sha, phases)
        content = canonical/destination.relative_to(root).as_posix()/'content'
    database = check_database(owned(destination, 'application.sqlite'), destination,
                              content, packages, samples)
    expected = baseline['databases']['restored']
    assert {key: value for key, value in database.items() if key != 'sha256'} == {
        key: value for key, value in expected.items() if key != 'sha256'}
    receipt = read(owned(destination, 'restored_from.json'))
    assert receipt['format'] == 'lexicon.application-restore.v1'
    assert receipt['source_database_sha256'] == source_sha
    assert receipt['restored_database_sha256'] == database['sha256'] == restore['restoredDatabaseSha256']
    assert receipt['packages'] == [{'book_id': book_id, 'package_id': book['packageSha256']}
                                   for book_id, (book, _) in sorted(packages.items())]
    result = dict(format='wordbook.p6.native-directory-restore-only.v1', runRoot=run.as_posix(),
                  fixtureSha256=catalog_sha, scope=scope, isolated=True, releaseAllowed=False,
                  realUserMigrationAllowed=False, baselineProofSha256=digest(baseline_path),
                  baselineRestoreMicros=prior['restoreMicros'], backupDatabaseSha256=source_sha,
                  restoredDatabase=database, reports=reports)
    if android:
        result['androidDevice'] = extra
        result['physicalAndroidDeviceTested'] = False
    return result


def main():
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('run', 'catalog', 'out'):
        parser.add_argument(f'--{key}', type=Path, required=True)
    parser.add_argument('--sha256', required=True)
    parser.add_argument('--platform', choices=('windows', 'android'), default='windows')
    parser.add_argument('--restore-only-baseline', type=Path, help='Verified full backup evidence for the platform')
    args = parser.parse_args()
    run = args.run.resolve(strict=True)
    catalog = args.catalog.resolve(strict=True)
    if args.restore_only_baseline is None:
        result = verify(run, catalog, args.sha256, args.platform)
        database_report = result['databases']
    else:
        result = verify_restore_only(run, catalog, args.sha256, args.restore_only_baseline.resolve(strict=True),
                                     args.platform)
        database_report = result['restoredDatabase']
    write(args.out, result)
    print(database_report)


if __name__ == '__main__':
    main()

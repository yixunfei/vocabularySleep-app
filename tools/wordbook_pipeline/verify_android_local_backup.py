"""Verify closed Android Profile backup and restore artifacts independently."""

import argparse
import math
import sqlite3
from contextlib import closing
from pathlib import Path

from inventory import digest
from local_backup_android import fixture_files
from verify_local_capacity import check_library_db, load_inputs, order_digest, owned, read
from local_capacity_android import write


def database_proof(path, historical, inputs):
    checked = check_library_db(path, 'canonical', historical, inputs)
    with closing(sqlite3.connect(path.as_uri() + '?mode=ro&immutable=1', uri=True)) as db:
        receipts = db.execute('SELECT session_id,question_index,payload FROM practice_answer_receipts '
                              'ORDER BY session_id,question_index').fetchall()
        checked['receiptPayloadSha256'] = order_digest(receipts)
        questions = db.execute('''
          SELECT i.*,s.book_id,s.book_item_id,s.entry_id FROM v2_practice_content_items i
          JOIN v2_study_items s ON s.study_id=i.study_id ORDER BY snapshot_id,question_index
        ''').fetchall()
        assert len(questions) == checked['queue'] == 12000
        checked['pinnedIdentitySha256'] = order_digest(questions)
        checked['contentRoot'] = db.execute('SELECT root FROM v2_content_meta').fetchone()[0]
        events = db.execute('SELECT * FROM word_memory_events ORDER BY id').fetchall()
        assert len(events) == 2
        checked['memoryEvents'] = len(events)
        checked['memoryEventSha256'] = order_digest(events)
    return checked


def detail_proof(path, samples, inputs):
    assert len(samples) == len({row['bookId'] for row in samples}) == 32
    assert {row['bookId'] for row in samples} == inputs.keys()
    with closing(sqlite3.connect(path.as_uri() + '?mode=ro&immutable=1', uri=True)) as db:
        for sample in samples:
            book = sample['bookId']
            head = db.execute('''
              SELECT w.id,w.word,s.study_id,b.package_id FROM v2_app_books b
              JOIN words w USING(wordbook_id) JOIN v2_app_word_refs r ON r.word_id=w.id
              JOIN v2_study_items s ON s.study_id=r.study_id
              WHERE b.book_id=? ORDER BY w.sort_index,w.id LIMIT 1
            ''', (book,)).fetchone()
            assert head == (sample['wordId'], sample['headword'], sample['studyId'], sample['packageId'])
            assert sample['headword'] == inputs[book]['normalized'][0]
    metrics = {}
    for name in ('firstDetailMicros', 'repeatDetailMicros'):
        samples_us = sorted(row[name] for row in samples)
        assert all(type(value) is int and value > 0 for value in samples_us)
        metrics[name] = dict(count=len(samples_us), min=samples_us[0],
                             p50=(samples_us[15]+samples_us[16])/2,
                             p95=samples_us[math.ceil(.95*len(samples_us))-1], max=samples_us[-1])
    return metrics


def verify(root, source, fixture):
    fixture_sha = digest(fixture)
    expected = fixture_files(source, fixture)
    staged, device = (read(owned(root, name)) for name in ('staged.json', 'device.json'))
    assert staged['fileSha256'] == expected and device['serial'] == staged['device']
    assert (device['airplane'], device['data'], device['wifi']) == ('1', '0', '0')
    artifacts = owned(root, 'pulled')
    exported = read(owned(artifacts, 'android-extraction.json'))
    assert (exported['root'], exported['device']) == (staged['root'], staged['device'])
    source_sidecars = exported['stagedSourceSidecars']
    assert not source_sidecars.keys() - {'-wal', '-shm'} and source_sidecars.get('-wal', 0) == 0
    actual = exported['fileSha256']
    assert set(actual) == {path.relative_to(artifacts).as_posix() for path in artifacts.rglob('*')
                           if path.is_file() and path != artifacts/'android-extraction.json'}
    assert all(digest(owned(artifacts, name)) == sha for name, sha in actual.items())
    backup, reopened = (read(owned(artifacts, f'{phase}-proof.json')) for phase in ('backup', 'reopen'))
    assert all(report['platform'] == 'android' and report['buildMode'] == 'profile'
               and type(report['pid']) is int and report['pid'] > 0 for report in (backup, reopened))
    assert backup['pid'] != reopened['pid']
    assert backup['pid'] == reopened['backupPid'] and backup['bookCount'] == 32
    assert 0 < backup['snapshotMicros'] <= backup['createMicros']
    assert all(type(backup[key]) is int and backup[key] > 0
               for key in ('snapshotMicros', 'createMicros', 'verifyMicros', 'restoreMicros'))
    assert type(reopened['openMicros']) is int and reopened['openMicros'] > 0
    for phase in ('backup', 'reopen'):
        assert 'All tests passed.' in owned(root, f'{phase}.log').read_text(encoding='utf-8-sig')
    directories = [backup['backupDirectory'], backup['restoredDirectory']]
    package_inputs = {name: sha for name, sha in expected.items() if name.startswith('content/')}
    for directory in directories:
        assert {name.removeprefix(f'{directory}/'): sha for name, sha in actual.items()
                if name.startswith(f'{directory}/content/')} == package_inputs
    copies = [owned(artifacts, f'{directory}/application.sqlite') for directory in directories]
    archived = owned(source, 'support/vocabulary.db')
    historical_path = owned(source, 'local-capacity-reopen.json')
    historical = read(historical_path)
    assert digest(historical_path) == read(owned(source, 'android-extraction.json'))['fileSha256'][historical_path.name]
    _, inputs = load_inputs(fixture)
    assert digest(archived) == expected['support/vocabulary.db']
    dbs = {label: database_proof(path, historical, inputs)
           for label, path in zip(('source', 'backup', 'restored'), (archived, *copies), strict=True)}
    for key in ('receiptPayloadSha256', 'queueOrderSha256', 'pinnedIdentitySha256',
                'memoryEventSha256', 'books', 'words', 'memoryEvents'):
        assert len({proof[key] for proof in dbs.values()}) == 1
    manifest = read(owned(artifacts, f'{directories[0]}/manifest.json'))
    receipt = read(owned(artifacts, f'{directories[1]}/restored_from.json'))
    packages = [{'book_id': book_id, 'package_id': record['row']['packageSha256']}
                for book_id, record in sorted(inputs.items())]
    assert manifest['release_allowed'] is False and manifest['packages'] == receipt['packages'] == packages
    assert manifest['database']['sha256'] == dbs['backup']['sha256'] == receipt['source_database_sha256']
    assert manifest['database']['bytes'] == dbs['backup']['bytes']
    assert receipt['restored_database_sha256'] == dbs['restored']['sha256']
    assert backup['databaseSha256'] == dbs['backup']['sha256']
    assert dbs['backup']['contentRoot'] == dbs['source']['contentRoot']
    assert dbs['restored']['contentRoot'] == f"{dbs['source']['contentRoot'].removesuffix('/content')}/{directories[1]}/content"
    detail = detail_proof(copies[1], reopened['details'], inputs)
    old_apks, new_apks = (read(owned(root, f'apks-{key}.json')) for key in ('before', 'restored'))
    assert old_apks == new_apks and len(new_apks) == 4
    assert all(digest(Path(row['path'])).upper() == row['sha256'] for row in new_apks)
    assert device['serial'] not in owned(root, 'devices-after.txt').read_text(encoding='utf-8-sig')
    apk = digest(owned(root, 'probe.apk'))
    assert apk == owned(root, 'probe-apk.sha256').read_text(encoding='utf-8').strip()
    return dict(
        format='wordbook.android-local-backup-profile.v1', platform='android', buildMode='profile',
        physicalAndroidDeviceTested=False, isolated=True, releaseAllowed=False, realUserMigrationAllowed=False,
        runRoot=root.as_posix(), device=device, fixtureSha256=fixture_sha, apkSha256=apk,
        stagedFiles=len(expected), exportedFiles=len(actual), packageFilesPerCopy=len(package_inputs),
        stagedSourceSidecars=source_sidecars,
        databaseProof=dbs, backup=backup, reopenedPid=reopened['pid'],
        reopenedCatalogMicros=reopened['openMicros'], crossBookDetails=detail,
        reportSha256={name: digest(owned(root, name)) for name in (
            'staged.json', 'backup.log', 'reopen.log', 'pulled/android-extraction.json',
            'pulled/backup-proof.json', 'pulled/reopen-proof.json',
        )},
    )


def main():
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('run', 'source', 'fixture', 'out'):
        parser.add_argument(f'--{key}', type=Path, required=True)
    args = parser.parse_args()
    result = verify(*(path.resolve(strict=True) for path in (args.run, args.source, args.fixture)))
    write(args.out, result)
    print(result['crossBookDetails'])
    print(f"Verified {result['stagedFiles']} staged and {result['exportedFiles']} exported files.")


if __name__ == '__main__':
    main()

"""Independently verify the Android filesystem ENOSPC rehearsal and closed SQLite files."""

import argparse
import json
import shutil
import sqlite3
import tarfile
import tempfile
import uuid
from contextlib import closing
from hashlib import sha256
from pathlib import Path, PurePosixPath

from inventory import digest


def read(path):
    return json.loads(path.read_text(encoding='utf-8-sig'))


def check_database(path):
    db = sqlite3.connect(path.as_uri() + '?mode=ro&immutable=1', uri=True)
    try:
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
        assert db.execute('PRAGMA foreign_key_check').fetchall() == []
        return db
    except BaseException:
        db.close()
        raise


def check_device(run, case, sha):
    device = read(run/'device.json')
    assert (device['serial'], device['avd'], device['avdProperty']) == (
        'emulator-5596', 'Lexicon_Plan633_Enospc', 'Lexicon_Plan633_Enospc')
    assert (device['kernelQemu'], device['airplane'], device['wifi'], device['data']) == ('1', '1', '0', '0')
    assert device['filesystemAfter'].startswith('ext3/4 4096 ')
    log = run/f'{case}.log'
    text = log.read_text(encoding='utf-8-sig')
    assert 'isolated migration retries after actual filesystem ENOSPC' in text
    assert 'All tests passed.' in text and 'EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK' not in text
    assert digest(run/f'{case}.apk') == sha == (run/f'{case}-apk.sha256').read_text().strip()
    originals = read(run/f'{case}-apks-before.json')
    assert originals == read(run/f'{case}-apks-restored.json') and len(originals) == 4
    assert all(digest(Path(record['path'])).upper() == record['sha256'] for record in originals)
    assert device['serial'] not in (run/'devices-after.txt').read_text(encoding='utf-8-sig')
    before, after = ([int(value) for value in (run/f'{case}-{phase}.stat').read_text().split()]
                     for phase in ('before', 'after'))
    assert len(before) == len(after) == 2 and min(*before, *after) > 0 and before[0] == after[0]
    return dict(device, logSha256=digest(log), freeBeforeBytes=before[0]*before[1],
                freeAfterBytes=after[0]*after[1])


def check_files(archive, members, target, proof, case):
    root = PurePosixPath(f'/data/data/group.zn.xianyushengxi/files/lexicon-runtime/{case}')
    snapshots = proof['selections']
    assert [row['generation'] for row in snapshots] == [1, 1, 2, 2, 3]
    assert snapshots[0] == snapshots[1] and snapshots[2] == snapshots[3]
    paths = [PurePosixPath(snapshots[i]['database']).relative_to(root) for i in (0, 2, 4)]
    assert paths[0] == PurePosixPath('source.sqlite') and len(set(paths)) == 3
    assert all(path.name == 'application.sqlite' and path.parts[0] == 'jobs' for path in paths[1:])
    forward, rollback = (proof[phase]['request'] for phase in ('forward', 'rollback'))
    assert uuid.UUID(forward).version == uuid.UUID(rollback).version == 4 and forward != rollback
    assert [row['requests'] for row in snapshots] == [[], [], [forward], [forward], [forward, rollback]]
    for phase in ('initialization', 'adoption', 'forward', 'rollback'):
        observation = proof[phase]
        assert observation['writeErrno'] == 28
        assert observation['sqliteResultCode'] == 13 and observation['sqliteExtendedResultCode'] & 0xFF == 13
        assert observation['availableDuringBytes'] == 0
        assert observation['availableBeforeBytes'] > 64*1024**2 and observation['availableAfterBytes'] > 64*1024**2
        assert observation['fillerBytes'] > 0 and observation['failedSql']
    assert 'filesystem-filler' not in members
    ledger = PurePosixPath('lexicon-runtime.sqlite')
    failed_initialization, failed_adoption, old_forward, old_rollback, canonical_at_forward = map(PurePosixPath, (
        'failed-initialization.sqlite', 'failed-adoption.sqlite', 'failed-forward.sqlite',
        'failed-rollback.sqlite', 'canonical-at-forward.sqlite',
    ))
    keys = ('sourceSha256', 'canonicalSha256', 'restoredSha256')
    records = {}
    for relative in (*paths, ledger, failed_initialization, failed_adoption, old_forward, old_rollback, canonical_at_forward):
        assert not any(relative.as_posix()+suffix in members for suffix in ('-wal', '-shm', '-journal'))
        member = members[relative.as_posix()]
        assert 0 <= member.size < 64*1024**2
        assert member.size > 0 or relative == failed_initialization
        filename = target/f'{len(records)}.sqlite'
        stream = archive.extractfile(member)
        with stream, filename.open('xb') as out:
            shutil.copyfileobj(stream, out)
        records[relative] = filename
    for relative, key in zip(paths, keys, strict=True):
        assert digest(records[relative]) == proof[key]
    assert digest(records[canonical_at_forward]) == proof['canonicalSha256AtForward']
    assert digest(records[failed_adoption]) == proof['adoption']['prefixSha256']
    assert proof['adoption']['resumedWordIds'] == proof['restoredWordIds'][1:]
    with closing(check_database(records[failed_initialization])) as db:
        assert db.execute('SELECT name FROM sqlite_master').fetchall() == []
    with closing(check_database(records[failed_adoption])) as db:
        assert db.execute('SELECT status,processed FROM v2_shadow_adoption_books WHERE old_book_id=?',
                          (proof['adoption']['bookId'],)).fetchall() == [('writing', 1)]
        assert db.execute('SELECT word_id FROM v2_app_word_refs').fetchall() == [(proof['restoredWordIds'][0],)]
        assert db.execute('SELECT count(*) FROM v2_mutations').fetchone() == (2,)
        assert db.execute('SELECT count(*) FROM v2_active_content').fetchone() == (0,)
    for relative, expected in ((old_forward, [(1, None)]), (old_rollback, [(1, None), (2, forward)])):
        with closing(check_database(records[relative])) as db:
            assert db.execute('SELECT generation,request_id FROM runtime_selections ORDER BY generation').fetchall() == expected
    with closing(check_database(records[ledger])) as db:
        assert db.execute('SELECT version,root FROM runtime_meta').fetchall() == [(1, root.as_posix())]
        assert db.execute('''SELECT generation,database_path,request_id,expected_generation,database_sha256
                             FROM runtime_selections ORDER BY generation''').fetchall() == [
            (1, paths[0].as_posix(), None, None, None),
            (2, paths[1].as_posix(), forward, 1, proof['canonicalSha256AtForward']),
            (3, paths[2].as_posix(), rollback, 2, proof['restoredSha256']),
        ]
        for table, generation, source, manifest in (
            ('runtime_rehearsal_forwards', 2, proof['sourceSha256'], paths[1].parent/'adoption.json'),
            ('runtime_rehearsal_rollbacks', 3, proof['canonicalSha256'], paths[2].parent/'rollback.json'),
        ):
            receipts = db.execute(f'SELECT generation,source_sha256,manifest_sha256 FROM {table}').fetchall()
            with archive.extractfile(members[manifest.as_posix()]) as source_stream:
                expected_manifest = sha256(source_stream.read()).hexdigest()
            assert receipts == [(generation, source, expected_manifest)]
    reopened = []
    for relative in paths:
        with closing(check_database(records[relative])) as db:
            assert db.execute('SELECT value,note FROM process_sentinel').fetchall() == [(b'\x00\xff\x80', 'keep untouched')]
            rows = db.execute('SELECT id,word,wordbook_id,sort_index,entry_uid FROM words ORDER BY id').fetchall()
            assert [row[0] for row in rows] == proof['restoredWordIds']
            setting = db.execute("SELECT value FROM settings WHERE key='filesystem-full-rehearsal'").fetchall()
            fields = db.execute('''SELECT id,word_id,field_key,field_value_json
                                   FROM word_fields ORDER BY id''').fetchall()
            reopened.append((rows, setting, fields))
    assert [row[:-1] for row in reopened[0][0]] == [row[:-1] for row in reopened[2][0]]
    assert reopened[1][0] == reopened[2][0] and reopened[0][2] == reopened[2][2]
    with closing(check_database(records[paths[1]])) as db:
        assert db.execute('SELECT local_id,study_id,legacy_word_id FROM v2_study_items ORDER BY local_id').fetchall() == [
            (row[0], row[-1], row[0]) for row in reopened[2][0]
        ]
    assert reopened[0][1] == [] and reopened[1][1] == reopened[2][1] == [('committed-after-forward',)]
    return {'integrity': 'ok', 'finalGeneration': 3, 'retainedRequests': [forward, rollback],
            'uncommittedLedgerGenerations': [1, 2], 'adoptionPrefixWords': 1, 'replayedAdoptionWords': 1,
            'preservedWordIds': proof['restoredWordIds'], 'preservedFieldIds': [row[0] for row in reopened[2][2]],
            'closedDatabaseSha256': {key: digest(records[path]) for path, key in zip(paths, keys, strict=True)},
            'selectionLedgerSha256': digest(records[ledger])}


def verify(run, case):
    archive_path = run/f'{case}.tar'
    sha = digest(run/f'{case}.apk')
    device = check_device(run, case, sha)
    with tarfile.open(archive_path, mode='r:') as archive:
        members = {}
        for item in archive:
            name = PurePosixPath(item.name)
            assert not name.is_absolute() and '..' not in name.parts and '\\' not in item.name
            assert item.isfile() or item.isdir()
            if item.isfile():
                assert name.as_posix() not in members
                members[name.as_posix()] = item
        assert '.practice-process-test' in members
        with archive.extractfile(members['filesystem-full.json']) as stream:
            proof = json.load(stream)
        assert proof['avd'] == device['avd'] and type(proof['pid']) is int and proof['pid'] > 0
        with tempfile.TemporaryDirectory(dir=run) as temporary:
            checked = check_files(archive, members, Path(temporary), proof, case)
    return dict(format='wordbook.p5.android-filesystem-enospc.v1', device=device, apkSha256=sha,
                archiveSha256=digest(archive_path), native=proof, checked=checked,
                isolated=True, physicalDevice=False, powerLossTested=False,
                realUserMigrationAllowed=False, releaseAllowed=False)


def main():
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--run', type=Path, required=True)
    parser.add_argument('--case', required=True)
    parser.add_argument('--out', type=Path, required=True)
    args = parser.parse_args()
    assert args.case.isascii() and args.case.replace('-', '').isalnum()
    proof = verify(args.run.resolve(strict=True), args.case)
    with args.out.open('x', encoding='utf-8', newline='\n') as stream:
        json.dump(proof, stream, indent=2, sort_keys=True, ensure_ascii=False)
        stream.write('\n')
    print(proof['checked'])


if __name__ == '__main__':
    main()

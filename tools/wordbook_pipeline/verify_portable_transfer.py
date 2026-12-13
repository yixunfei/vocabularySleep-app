"""Independently verify the closed Android → Windows → Android v2 backup transfer."""

import argparse
import json
import re
from hashlib import sha256
from pathlib import Path, PurePosixPath, PureWindowsPath

from inventory import digest
from local_capacity_android import APP, write
from verify_local_capacity import owned, read
from verify_projected_real50k import closed_database


SETTING = 'backupPickerProbe'
SESSION = 'portable-transfer-flashcard'


def checksums(root):
    return {path.relative_to(root).as_posix(): digest(path) for path in root.rglob('*') if path.is_file()}


def backup(root, files, version, packages):
    assert checksums(root) == files
    manifest = read(owned(root, 'manifest.json'))
    db = owned(root, 'application.sqlite')
    assert manifest['format'] == f'lexicon.application-backup.{version}' and manifest['release_allowed'] is False
    assert [(row['book_id'], row['package_id']) for row in manifest['packages']] == packages
    assert manifest['database'] == dict(path=db.name, bytes=db.stat().st_size, sha256=files[db.name])
    return db


def application(path, setting, packages, *, answered, frozen):
    with closed_database(path) as db:
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
        assert not db.execute('PRAGMA foreign_key_check').fetchall()
        assert db.execute('SELECT value FROM settings WHERE key=?', (SETTING,)).fetchall() == [(setting,)]
        assert db.execute('SELECT book_id,package_id FROM v2_content_packages ORDER BY 1,2').fetchall() == packages
        book, active = packages[0]
        assert db.execute('SELECT book_id,package_id,generation FROM v2_active_content').fetchall() == [
            (book, active, len(packages))]
        (identity,) = db.execute('SELECT local_id,study_id,book_id,book_item_id,entry_id FROM v2_study_items').fetchall()
        assert db.execute('SELECT id,word FROM words').fetchall() == [(identity[0], 'gift')]
        actual_root, = db.execute('SELECT root FROM v2_content_meta').fetchone()
        tables = {name for name, in db.execute("SELECT name FROM sqlite_schema WHERE type='table'")}
        if frozen is not None:
            assert db.execute('SELECT sha256,bytes FROM v2_frozen_media').fetchall() == [(frozen, 4)]
        else:
            assert 'v2_frozen_media' not in tables
        (events,) = db.execute('SELECT count(*) FROM word_memory_events').fetchone()
        if not answered:
            assert events == 0
            for name in ('practice_sessions', 'practice_answer_receipts'):
                if name in tables:
                    assert db.execute(f'SELECT count(*) FROM {name}').fetchone() == (0,)
            assert not db.execute('SELECT 1 FROM v2_practice_content_items').fetchall()
            return actual_root, identity, None
        assert events == 1
        word, study, _, item, entry = identity
        assert db.execute('SELECT session_id,total,cursor,remembered FROM practice_sessions').fetchall() == [(SESSION, 1, 1, 1)]
        session, index, payload = db.execute('SELECT session_id,question_index,payload FROM practice_answer_receipts').fetchone()
        assert (session, index) == (SESSION, 0)
        value = json.loads(payload)
        assert (value['entry']['id'], value['entry']['entryUid'], value['remembered']) == (word, study, True)
        ref = value['contentReference']
        assert tuple(ref[k] for k in ('package_id', 'study_id', 'book_id', 'book_item_id', 'entry_id')) == (
            active, study, book, item, entry)
        assert db.execute('SELECT snapshot_id,question_index,word_id,study_id,package_id,revision,ordinal FROM '
                          'v2_practice_content_items').fetchall() == [
            (value['contentSnapshotId'], 0, word, study, active, ref['revision'], 1)]
        event, = db.execute('SELECT * FROM word_memory_events').fetchall()
        assert event[1:3] == (word, 'remembered')
        return actual_root, identity, (payload, event)


def verify_receiver(root, platform, phases, source_files, packages, seed, frozen):
    confirmed, reopened = (read(owned(root, name)) for name in phases)
    assert all(row['platform'] == platform and type(row['pid']) is int and row['pid'] > 0 and row['generation'] == 2
               for row in (confirmed, reopened))
    assert confirmed['pid'] != reopened['pid'] and confirmed['database'] == reopened['database']
    rel = PurePosixPath(reopened['database'])
    assert re.fullmatch(r'r/r-[a-f0-9]{32}/application\.sqlite', str(rel))
    restored = owned(root, str(rel.parent))
    copied = {name: sha for name, sha in source_files.items() if name.startswith('content/')}
    assert checksums(restored/'content') == {name.removeprefix('content/'): sha for name, sha in copied.items()}
    receipt_path = owned(restored, 'restored_from.json')
    receipt = read(receipt_path)
    assert receipt['format'] == 'lexicon.application-restore.v1'
    assert receipt['source_database_sha256'] == source_files['application.sqlite']
    assert [(row['book_id'], row['package_id']) for row in receipt['packages']] == packages
    ledger = owned(root, 'lexicon-runtime.sqlite')
    with closed_database(ledger) as db:
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
        initial, selected = db.execute('SELECT * FROM runtime_selections ORDER BY generation').fetchall()
        gen, db_path, content, request, previous, database_hash = selected
        assert initial[0] == previous == 1 and initial[1].replace('\\', '/') == 'support/vocabulary.db'
        assert initial[2:] == ('content', None, None, None)
        assert (gen, db_path.replace('\\', '/'), content.replace('\\', '/'), database_hash) == (
            2, str(rel), str(rel.parent/'content'), receipt['restored_database_sha256'])
        assert re.fullmatch(r'[0-9a-f-]{36}', request) and re.fullmatch(r'[0-9a-f]{64}', database_hash)

    receiver_packages = [packages[1]]
    receiver = f'receiver-{platform}'
    safety_path = owned(root, confirmed['safety'])
    safety_files = checksums(safety_path)
    prefix = f'content/versions/{packages[0][0]}/{packages[1][1]}/'
    assert safety_files.keys() == {'manifest.json', 'application.sqlite', *(prefix+name for name in seed)}
    assert all(safety_files[prefix+name] == sha for name, sha in seed.items())
    safety_db = backup(safety_path, safety_files, 'v1', receiver_packages)
    target_db = owned(root, 'support/vocabulary.db')
    assert application(target_db, receiver, receiver_packages, answered=False, frozen=None) == application(
        safety_db, receiver, receiver_packages, answered=False, frozen=None)
    path = owned(root, str(rel))
    registration, identity, answer = application(path, 'returned-by-windows', packages, answered=True, frozen=frozen)
    if platform == 'windows':
        assert PureWindowsPath(registration) == PureWindowsPath(restored/'content')
    else:
        assert (PurePosixPath(registration).is_absolute() and
                registration.endswith(f'/files/lexicon-runtime/crossportable/{rel.parent}/content'))
    assert (reopened['wordId'], reopened['studyId'], reopened['package'], reopened['cursor']) == (
        *identity[:2], packages[0][1], 1)
    result = dict(confirmedPid=confirmed['pid'], reopenedPid=reopened['pid'], generation=2,
                  originalDatabaseSha256=digest(target_db), restoredDatabaseSha256=digest(path),
                  safetyManifestSha256=safety_files['manifest.json'], selectionSha256=digest(ledger),
                  receiptSha256=digest(receipt_path), retainedPackages=len(packages), copiedContentFiles=len(copied))
    return result, registration, identity, answer, reopened


def verify(run, source, source_proof):
    original = read(source_proof)
    assert original['format'] == 'wordbook.p4.android-backup-picker.v2' and original['releaseAllowed'] is False
    source_files = original['v2SourceSha256']
    book, active, frozen = (original['prepared'][key] for key in ('book', 'activePackage', 'frozen'))
    retained = next(row['package_id'] for row in read(source/'manifest.json')['packages'] if row['package_id'] != active)
    packages = [(book, active), (book, retained)]
    source_db = backup(source, source_files, 'v2', packages)
    source_root, identity, _ = application(source_db, 'saved', packages, answered=False, frozen=frozen)
    assert PurePosixPath(source_root).is_absolute() and identity[1] == original['reopened']['studyId']
    frozen_path = f'content/media/{frozen}'
    assert owned(source, frozen_path).read_bytes() == bytes([0, 1, 2, 255])

    windows = owned(run, 'w')
    assert not (windows/'i.lxb').exists() and checksums(owned(windows, 'm.lxb')) == source_files
    seed = checksums(owned(windows, 'seed'))
    win, registration, windows_identity, windows_answer, exported = verify_receiver(
        windows, 'windows', ('transfer-confirmed.json', 'transfer-exported.json'), source_files, packages, seed, frozen)
    returned = owned(windows, exported['backup'])
    returned_files = checksums(returned)
    assert returned_files.keys() == source_files.keys()
    assert all(returned_files[path] == sha for path, sha in source_files.items() if path.startswith('content/'))
    assert returned_files['application.sqlite'] == exported['databaseSha256'] != source_files['application.sqlite']
    returned_db = backup(returned, returned_files, 'v2', packages)
    assert application(returned_db, 'returned-by-windows', packages, answered=True, frozen=frozen) == (
        registration, windows_identity, windows_answer)

    android = owned(run, 'a')
    result = read(owned(android, 'transport.json'))
    assert result['windowsBackupSha256'] == returned_files and result['seedFileSha256'] == seed
    assert result['sourceMovedBeforeConfirm'] is result['nativeCacheReleased'] is True
    assert result['closedFilesSha256'] == checksums(owned(android, 'closed'))
    receiver, _, android_identity, android_answer, _ = verify_receiver(
        owned(android, 'closed'), 'android', ('transfer-confirmed.json', 'transfer-reopened.json'),
        returned_files, packages, seed, frozen)
    assert identity == windows_identity == android_identity and windows_answer == android_answer
    for phase in ('pick', 'preview'):
        marker = read(owned(android, f'closed/transfer-{phase}.json'))
        assert marker['pid'] == receiver['confirmedPid'] and marker['platform'] == 'android'
    assert len(result['uiSha256']) >= 4
    assert all(digest(owned(android, name)) == sha for name, sha in result['uiSha256'].items())
    for phase, sha in result['logsSha256'].items():
        assert digest(owned(android, f'{phase}.log')) == sha
    for phase in ('restore', 'export'):
        assert 'All tests passed.' in owned(run, f'windows-{phase}.log').read_text(encoding='utf-8-sig')
    device = read(owned(run, 'device.json'))
    assert (device['kernelQemu'], device['airplane'], device['wifi'], device['data']) == ('1', '1', '0', '0')
    assert device['readOnly'] is True and re.fullmatch(r'emulator-\d+', device['serial'])
    shutdown = owned(run, 'devices-verified-after.txt').read_text()
    assert 'List of devices attached' in shutdown and not re.search(rf"^{device['serial']}\s", shutdown, re.M)
    assert device['avd'] == device['avdProperty'] and re.fullmatch(r'[a-f0-9-]{36}', device['bootId'])
    before, after = (read(owned(run, f'apks-{phase}.json')) for phase in ('before', 'restored'))
    assert len(before) == 4 and before == after
    assert result['apkSha256'] == digest(owned(run, 'probe.apk'))
    probe = read(owned(run, 'windows-probe.json'))
    assert all(re.fullmatch(r'[0-9a-f]{64}', probe[key]) for key in ('exeSha256', 'aotSha256', 'probeSha256'))
    assert owned(run, 'android-probe-source.sha256').read_text().strip() == probe['probeSha256']
    return dict(format='wordbook.p4.native-portable-transfer.v1', releaseAllowed=False, realUserMigrationAllowed=False,
                physicalAndroidDeviceTested=False, isolated=True, windows=win, android=receiver,
                studyId=identity[1], bookId=book, packageId=active, retainedPackageId=retained, frozenSha256=frozen,
                answerPayloadSha256=sha256(windows_answer[0].encode()).hexdigest(), answerReceipts=1, memoryEvents=1,
                originalFilesSha256=source_files, returnedFilesSha256=returned_files,
                sourceEvidenceSha256=digest(source_proof), windowsProbeSha256=digest(owned(run, 'windows-probe.json')),
                androidTransportSha256=digest(owned(android, 'transport.json')), androidApkSha256=result['apkSha256'],
                androidWindowsSha256=result['uiSha256'], androidDeviceSha256=digest(owned(run, 'device.json')),
                androidClosedFiles=len(result['closedFilesSha256']), androidSourceMovedBeforeConfirm=True,
                androidPickerCacheReleased=True, dedicatedAndroidInstanceClosed=True)


def main():
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    for argument in ('run', 'source', 'source-evidence', 'out'):
        parser.add_argument(f'--{argument}', required=True, type=Path)
    args = parser.parse_args()
    result = verify(args.run.resolve(strict=True), args.source.resolve(strict=True),
                    args.source_evidence.resolve(strict=True))
    write(args.out, result)
    print(f"Verified two process restarts, {len(result['originalFilesSha256'])} files each way and a persisted answer.")


if __name__ == '__main__':
    main()
